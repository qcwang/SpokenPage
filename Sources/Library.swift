import Foundation
import AVFoundation

enum DraftKind: String, CaseIterable {
    case minutes = "简报纪要", polish = "精修稿", transcript = "原稿"
}
// Recognize plain section labels in existing drafts without rewriting them.
enum BriefSection: String {
    case discussion = "讨论要点", decisions = "已确认事项", tasks = "待办事项", questions = "待确认问题"
}

struct Draft: Codable {
    var body: String
    var sourceRevision: Int
}
struct BriefExchange: Identifiable, Codable {
    var id = UUID()
    var date = Date()
    let question: String
    let version: UUID?
    var answer: String?
}
struct Project: Identifiable, Codable {
    var id = UUID()
    var title: String
    var updated = Date()
    var duration: Double = 0
    var audio: String
    var transcript = ""
    // Optional for projects created before speaker recognition was available.
    var previousTranscript: String?

    static let reviewMarker = "【转写待核对 "
    private static let reviewNotice = "部分片段未能转写，已在原稿中标出时间。请回听核对。"
    var firstReviewTime: Double? {
        guard let marker = transcript.range(of: Self.reviewMarker),
              let stamp = transcript[marker.upperBound...].split(separator: "–", maxSplits: 1).first else { return nil }
        let fields = stamp.split(separator: ":", omittingEmptySubsequences: false)
        guard fields.count == 3, let hour = Int(fields[0]), hour >= 0,
              let minute = Int(fields[1]), (0..<60).contains(minute),
              let second = Int(fields[2]), (0..<60).contains(second) else { return nil }
        return Double(hour) * 3600 + Double(minute * 60 + second)
    }
    private var interruptedByLength: Bool { message.hasPrefix("某一段转写过长") }
    var transcriptionNotice: String {
        if interruptedByLength {
            return "上次转写因片段过长中断。重新转写时会自动拆分，无需剪辑原音。"
        }
        return message
    }
    var openingDraft: DraftKind { transcript.isEmpty && interruptedByLength ? .transcript : .minutes }

    mutating func replaceTranscript(_ text: String) {
        if transcript == text {
            message = text.contains(Self.reviewMarker) ? Self.reviewNotice : ""
            return
        }
        if !transcript.isEmpty { previousTranscript = transcript }
        set(text, for: .transcript)
    }

    var revision = 0
    var polish: Draft?
    var minutes: Draft?
    // Legacy projects have neither field. Keep history independent of draft replacement.
    var briefVersion: UUID?
    var questions: [BriefExchange]?
    var message = ""
    var schema = 1
    func text(_ k: DraftKind) -> String {
        switch k {
        case .transcript: return transcript
        case .polish: return polish?.body ?? ""
        case .minutes: return minutes?.body ?? ""
        }
    }
    func stale(_ k: DraftKind) -> Bool {
        guard k != .transcript, let d = k == .polish ? polish : minutes else { return false }
        return d.sourceRevision != revision
    }
    mutating func set(_ content: String, for k: DraftKind, from source: Int? = nil) {
        switch k {
        case .transcript:
            if content != transcript { revision += 1 }
            transcript = content
            message = content.contains(Self.reviewMarker) ? Self.reviewNotice : ""
        case .polish: polish = Draft(body: content, sourceRevision: source ?? polish?.sourceRevision ?? revision)
        case .minutes:
            if minutes?.body != content { briefVersion = UUID() }
            minutes = Draft(body: content, sourceRevision: source ?? minutes?.sourceRevision ?? revision)
        }
        updated = Date()
    }
    func matches(_ term: String) -> Bool {
        term.isEmpty || title.localizedCaseInsensitiveContains(term) ||
        DraftKind.allCases.contains { text($0).localizedCaseInsensitiveContains(term) } ||
        questions?.contains { $0.question.localizedCaseInsensitiveContains(term) ||
            $0.answer?.localizedCaseInsensitiveContains(term) == true } == true
    }
    func exported(_ k: DraftKind, markdown: Bool) -> String {
        guard markdown else { return text(k) }
        let body = text(k).components(separatedBy: "\n").map { line in
            if k == .minutes && BriefSection(rawValue: line.trimmingCharacters(in: .whitespaces)) != nil {
                return "## " + line
            }
            return line
        }.joined(separator: "\n")
        return "# \(title) · \(k.rawValue)\n\n" + body
    }
}

struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct Library {
    var root: URL
    static var standard: Library {
        Library(root: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SpokenPage/Projects", isDirectory: true))
    }
    func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    func audio(_ p: Project) -> URL { folder(p.id).appendingPathComponent(p.audio) }
    func prepare(_ p: Project) throws {
        try FileManager.default.createDirectory(at: folder(p.id), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }
    func write(_ p: Project) throws {
        try JSONEncoder().encode(p).write(to: folder(p.id).appendingPathComponent("project.json"), options: .atomic)
    }
    func read() -> ([Project], Int) {
        var skipped = 0
        var items: [Project] = []
        let files = FileManager.default
        guard files.fileExists(atPath: root.path) else { return ([],0) }
        guard let contents = try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return ([],1) }
        for dir in contents {
            guard let id = UUID(uuidString: dir.lastPathComponent) else { continue }
            let json = dir.appendingPathComponent("project.json")
            do {
                if files.fileExists(atPath: json.path) {
                    let p = try JSONDecoder().decode(Project.self, from: Data(contentsOf: json))
                    guard p.id == id, p.schema == 1, (p.audio as NSString).lastPathComponent == p.audio else {
                        throw Failure("记录版本异常")
                    }
                    items.append(p)
                } else if files.fileExists(atPath: dir.appendingPathComponent("recording.caf").path) {
                    var p = Project(id:id, title:"恢复的录音", audio:"recording.caf", message:"录音中断，已恢复可回听部分")
                    p.duration = try AudioTools.duration(audio(p))
                    try write(p)
                    items.append(p)
                }
            } catch { skipped += 1 }
        }
        return (items.sorted { $0.updated > $1.updated }, skipped)
    }
    func ingest(_ url: URL) throws -> Project {
        let ext = url.pathExtension.lowercased()
        guard url.isFileURL, ["wav","mp3","m4a"].contains(ext) else { throw Failure("请打开一个 M4A、WAV 或 MP3 音频文件。") }
        var p = Project(title: url.deletingPathExtension().lastPathComponent, audio:"source."+ext, message:"等待转写")
        try prepare(p)
        do {
            try FileManager.default.copyItem(at: url.resolvingSymlinksInPath(), to: audio(p))
            p.duration = try AudioTools.duration(audio(p))
            try write(p)
            return p
        } catch {
            try? FileManager.default.removeItem(at: folder(p.id))
            throw error
        }
    }
}

enum AudioTools {
    static func duration(_ url: URL) throws -> Double {
        let file = try AVAudioFile(forReading: url)
        guard file.length > 0, let b = AVAudioPCMBuffer(pcmFormat:file.processingFormat, frameCapacity:4096) else {
            throw Failure("文件没有可读取的音频。")
        }
        try file.read(into:b)
        let duration = Double(file.length) / file.processingFormat.sampleRate
        guard b.frameLength > 0, duration.isFinite && duration > 0 else { throw Failure("未能解码音频。") }
        return duration
    }
    static func peaks(_ url: URL) throws -> [Double] {
        let f = try AVAudioFile(forReading:url)
        guard f.length > 0, let buffer = AVAudioPCMBuffer(pcmFormat:f.processingFormat,frameCapacity:8192) else { return [] }
        var bins = [Float](repeating:0,count:192)
        let total = Int(f.length)
        while f.framePosition < f.length {
            try Task.checkCancellation()
            let start = Int(f.framePosition)
            try f.read(into:buffer)
            guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { break }
            for i in stride(from:0,to:Int(buffer.frameLength),by:8) {
                let slot = min(bins.count - 1,(start+i)*bins.count/total)
                bins[slot] = max(bins[slot], abs(data[0][i]))
            }
        }
        let peak = max(0.005,bins.max() ?? 0)
        return bins.map { sqrt(Double($0/peak)) }
    }
}

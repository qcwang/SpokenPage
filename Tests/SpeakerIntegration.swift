// Exercise the real Swift host with the sherpa-onnx four-speaker Chinese fixture.
import Foundation

@main struct SpeakerIntegration {
    static func labels(_ text: String) -> [String] {
        text.components(separatedBy: .newlines).compactMap { line in
            guard line.hasPrefix("说话人"), let colon = line.firstIndex(of: "：") else { return nil }
            return String(line[..<colon])
        }
    }

    static func main() throws {
        let testRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: testRoot) }
        let db = Library(root: testRoot)
        let input = URL(fileURLWithPath: CommandLine.arguments[1])
        var project = try db.ingest(input)
        let url = db.audio(project)
        let expected = ["A", "B", "C", "A", "D", "C", "A"].map { "说话人" + $0 }
        let models = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Models")
        let paths = ["asr": models.appendingPathComponent(ModelKind.asr.folder).path,
                     "lm": models.appendingPathComponent(ModelKind.lm.folder).path,
                     "speakers": URL(fileURLWithPath: "Engine/Speakers").standardizedFileURL.path]
        let auto = try EngineJob(paths: paths).run(kind: .transcript, source: project, url: url) { _ in }
        print("自动分组", labels(auto))
        precondition(labels(auto) == expected)
        project.transcript = "此前校对的内容"
        project.replaceTranscript(auto)
        try db.write(project)
        let saved = db.read().0[0]
        precondition(saved.previousTranscript == "此前校对的内容" && saved.transcript == auto)
        for md in [false, true] {
            precondition(labels(saved.exported(.transcript, markdown: md)) == expected)
        }
        let fixed = try EngineJob(paths: paths).run(kind: .transcript, source: saved, url: url, speakers: 4) { _ in }
        print("指定四人", labels(fixed))
        precondition(labels(fixed) == expected)
        let clean = try EngineJob(paths: paths).run(kind: .polish, source: saved, url: url) { _ in }
        precondition(labels(clean) == expected)
        precondition(!clean.contains("办公搬迁") && !clean.contains("老赵"))
        project.replaceTranscript(saved.previousTranscript!)
        precondition(project.transcript == "此前校对的内容" && project.previousTranscript == auto)
        print("PASS 自动识别、指定人数、同一人再次发言、精修、磁盘重读、备份、TXT 与 Markdown")
    }
}

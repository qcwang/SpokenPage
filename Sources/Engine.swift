import Foundation

struct Runtime {
    let root: URL
    let python: URL
    let worker: URL
    init() {
        if let resources = Bundle.main.resourceURL,
           let script = Bundle.main.url(forResource: "worker", withExtension: "py"),
           Bundle.main.object(forInfoDictionaryKey: "RuntimeBase") == nil {
            root = resources
            python = resources.appendingPathComponent("Runtime/bin/python3")
            worker = script
            return
        }
        root = URL(fileURLWithPath: Bundle.main.object(forInfoDictionaryKey:"RuntimeBase") as? String
                       ?? FileManager.default.currentDirectoryPath)
        python = root.appendingPathComponent(".venv/bin/python3")
        worker = Bundle.main.url(forResource:"worker",withExtension:"py") ?? root.appendingPathComponent("Engine/worker.py")
    }
    var installed: Bool {
        FileManager.default.isExecutableFile(atPath: python.path) &&
        FileManager.default.isReadableFile(atPath: worker.path)
    }
}

enum ModelKind: String, CaseIterable {
    case asr, lm, speakers
    var folder: String {
        switch self {
        case .asr: return "Qwen3-ASR-1.7B-8bit"
        case .lm: return "Qwen3-4B-MLX-4bit"
        case .speakers: return "Speakers"
        }
    }
    var title: String {
        switch self {
        case .asr: return "语音转写"
        case .lm: return "精修、简报与提问"
        case .speakers: return "区分说话人"
        }
    }
    func path(in paths: [String: String]) -> String? {
        guard let path = paths[rawValue], path.hasPrefix("/") else { return nil }
        let files = self == .speakers ? ["segmentation.onnx", "embedding.onnx"] :
            ["config.json", "model.safetensors", "tokenizer_config.json"] +
            (self == .asr ? ["preprocessor_config.json", "vocab.json", "merges.txt"] : ["tokenizer.json"])
        return files.allSatisfy { FileManager.default.isReadableFile(atPath: path + "/" + $0) } ? path : nil
    }
}

// Worker output is a stream of JSON lines. Only the parent can commit a draft.
final class EngineJob: @unchecked Sendable {
    private var process: Process?
    private var stopped = false
    private let lock = NSLock()
    private let runtime = Runtime()
    private let paths: [String: String]
    init(paths: [String: String] = [:]) { self.paths = paths }

    func configure(_ kind: ModelKind, url: URL, download: Bool, progress: (String) -> Void) throws -> String {
        let helper = runtime.worker.deletingLastPathComponent().appendingPathComponent("model_install.py")
        let payload = ["action": download ? "download" : "link", "kind": kind.rawValue, "path": url.path]
        return try execute(helper, inputData: JSONEncoder().encode(payload),
                           directory: helper.deletingLastPathComponent(), progress: progress)
    }
    func cancel() {
        lock.lock()
        stopped = true
        if let process, process.isRunning { process.terminate() }
        lock.unlock()
    }
    private func launch(_ p: Process) throws {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped else { throw CancellationError() }
        try p.run()
        process = p
    }
    private struct Request: Encodable {
        let action, audio, text, modelPath: String
        let speakerPath: String?
        let speakers: Int
        let question: String?
    }
    func run(kind: DraftKind, source: Project, url: URL, speakers: Int = 0, question: String? = nil,
             progress: (String) -> Void) throws -> String {
        guard question == nil || kind == .minutes else { throw Failure("请在简报纪要中提问。") }
        let asr = kind == .transcript
        guard runtime.installed else { throw Failure("未找到推理环境。请在项目中运行 Engine/bootstrap.sh 并重新构建。") }
        guard let model = (asr ? ModelKind.asr : .lm).path(in: paths) else {
            throw Failure("请在设置中配置对应的本地模型。")
        }
        let voices = asr && speakers != 1 ? ModelKind.speakers.path(in: paths) : nil
        if asr && speakers != 1 && voices == nil { throw Failure("请在设置中配置说话人模型，或选择普通转写。") }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("SpokenPage-" + UUID().uuidString)
        try FileManager.default.createDirectory(at:tmp,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? FileManager.default.removeItem(at:tmp) }
        let audio = tmp.appendingPathComponent("input.wav")
        if asr {
            progress("正在准备音频")
            let convert = Process()
            convert.executableURL = URL(fileURLWithPath:"/usr/bin/afconvert")
            convert.arguments = ["-f","WAVE","-d","LEI16@16000","-c","1",url.path,audio.path]
            try launch(convert)
            convert.waitUntilExit()
            guard convert.terminationStatus == 0 else { throw Failure("音频解码失败，请检查原音。") }
        }
        let action = question != nil ? "ask" : asr ? "transcribe" : (kind == .polish ? "polish" : "minutes")
        let material = question != nil ? source.text(.minutes) : asr ? "" : source.transcript
        let request = Request(action: action, audio: asr ? audio.path : "", text: material,
                              modelPath: model, speakerPath: voices, speakers: speakers, question: question)
        let result = try execute(runtime.worker, inputData: JSONEncoder().encode(request),
                                 directory: tmp, progress: progress)
        guard !result.isEmpty else { throw Failure(asr ? "未识别到语音，请回听或手动录入。" : "没有生成有效内容，请核对原稿后重试。") }
        if question != nil && result != "找不到相关信息" {
            // Quotes must survive a second check against the exact brief sent for this turn.
            guard result.split(whereSeparator: \.isNewline).allSatisfy({ material.contains($0) })
            else { return "找不到相关信息" }
        }
        return result
    }

    private func execute(_ script: URL, inputData: Data, directory: URL, progress: (String) -> Void) throws -> String {
        let task = Process()
        task.executableURL = runtime.python
        task.arguments = ["-I", "-B", "-u", script.path]
        task.currentDirectoryURL = directory
        var env = ProcessInfo.processInfo.environment
        env["HF_HUB_OFFLINE"] = "1"
        env["HF_HUB_DISABLE_TELEMETRY"] = "1"
        env["TRANSFORMERS_OFFLINE"] = "1"
        task.environment = env
        let input = Pipe(), output = Pipe()
        task.standardInput = input
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        var json = inputData
        json.append(10)
        try launch(task)
        do {
            try input.fileHandleForWriting.write(contentsOf:json)
            try input.fileHandleForWriting.close()
        } catch {
            cancel()
            throw Failure("推理服务启动失败，请检查本地运行环境。")
        }
        var result = "", problem = "", buffer = Data()
        func event(_ line: Data) {
            guard let fields = try? JSONSerialization.jsonObject(with:line) as? [String:Any] else { return }
            if let phase = fields["status"] as? String { progress(phase) }
            if let text = fields["text"] as? String { result = text.trimmingCharacters(in:.whitespacesAndNewlines) }
            if let error = fields["error"] as? String { problem = error }
        }
        while true {
            let data = output.fileHandleForReading.availableData
            if data.isEmpty { break }
            buffer.append(data)
            while let end = buffer.firstIndex(of:10) {
                event(Data(buffer[..<end]))
                buffer.removeSubrange(...end)
            }
        }
        if !buffer.isEmpty { event(buffer) }
        task.waitUntilExit()
        if !problem.isEmpty { throw Failure(problem) }
        guard task.terminationStatus == 0 else { throw Failure("本地模型未完成任务，请检查运行环境和可用内存。") }
        return result
    }
}

import Foundation

actor LiveWhisperTranscriber {
    private var process: Process?
    private var inputHandle: FileHandle?
    private var outputHandle: FileHandle?
    private var settings: AppSettings?

    func transcribe(audioURL: URL, settings: AppSettings, scriptURL: URL) async throws -> String {
        try startIfNeeded(settings: settings, scriptURL: scriptURL)

        guard let inputHandle, let outputHandle else {
            throw LocalScribeError.processFailed("Live transcription worker is not running.")
        }

        let request = ["audio": audioURL.path]
        let data = try JSONSerialization.data(withJSONObject: request)
        guard var line = String(data: data, encoding: .utf8) else {
            throw LocalScribeError.processFailed("Could not encode live transcription request.")
        }
        line.append("\n")
        try inputHandle.write(contentsOf: Data(line.utf8))

        let responseLine = try await readLine(from: outputHandle)
        let responseData = Data(responseLine.utf8)
        let object = try JSONSerialization.jsonObject(with: responseData) as? [String: Any]

        if let error = object?["error"] as? String {
            throw LocalScribeError.processFailed(error)
        }

        return (object?["text"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func stop() {
        try? inputHandle?.close()
        process?.terminate()
        process = nil
        inputHandle = nil
        outputHandle = nil
        settings = nil
    }

    private func startIfNeeded(settings: AppSettings, scriptURL: URL) throws {
        if let process, process.isRunning, self.settings == settings {
            return
        }

        stop()

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [
            settings.pythonExecutable,
            scriptURL.path,
            "--model", settings.liveWhisperModel,
            "--language", settings.language
        ]
        process.environment = Self.processEnvironment()

        let inputPipe = Pipe()
        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardInput = inputPipe
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        try process.run()

        self.process = process
        self.inputHandle = inputPipe.fileHandleForWriting
        self.outputHandle = outputPipe.fileHandleForReading
        self.settings = settings
    }

    private static func processEnvironment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin"
        ].joined(separator: ":")
        environment["HF_HUB_DISABLE_XET"] = "1"
        environment["HF_HUB_ETAG_TIMEOUT"] = "30"
        environment["HF_HUB_DOWNLOAD_TIMEOUT"] = "60"
        return environment
    }

    private func readLine(from handle: FileHandle) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            var data = Data()

            while true {
                let byte = handle.readData(ofLength: 1)
                if byte.isEmpty {
                    throw LocalScribeError.processFailed("Live transcription worker stopped unexpectedly.")
                }
                if byte.first == 10 {
                    break
                }
                data.append(byte)
            }

            return String(data: data, encoding: .utf8) ?? ""
        }.value
    }
}

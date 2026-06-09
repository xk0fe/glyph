import Foundation

final class MLXService {
    func transcribe(audioURL: URL, settings: AppSettings) async throws -> String {
        let script = try scriptURL(named: "transcribe.py")
        let arguments = [
            settings.pythonExecutable,
            script.path,
            "--audio", audioURL.path,
            "--model", settings.finalWhisperModel,
            "--language", settings.language
        ]

        let output = try await runEnv(arguments: arguments)
        let data = Data(output.utf8)
        let response = try JSONDecoder().decode(TranscriptResponse.self, from: data)
        let text = response.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            throw LocalScribeError.invalidTranscript
        }
        return text
    }

    func summarize(
        transcript: String,
        userNotes: String,
        prompt: PromptTemplate,
        settings: AppSettings
    ) async throws -> String {
        let script = try scriptURL(named: "summarize.py")
        let arguments = [
            settings.pythonExecutable,
            script.path,
            "--model", settings.llmModel,
            "--max-tokens", "\(settings.summaryTokenLimit)"
        ]

        let payload: [String: String] = [
            "prompt_name": prompt.name,
            "system_prompt": prompt.systemPrompt,
            "user_notes": userNotes,
            "transcript": transcript
        ]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        let input = String(data: data, encoding: .utf8) ?? "{}"

        return try await runEnv(arguments: arguments, standardInput: input)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func generateTitle(summary: String, settings: AppSettings) async throws -> String {
        let script = try scriptURL(named: "summarize.py")
        let arguments = [
            settings.pythonExecutable,
            script.path,
            "--model", settings.llmModel,
            "--max-tokens", "32"
        ]

        let payload: [String: String] = [
            "prompt_name": "Recording Title",
            "system_prompt": """
            Create a concise title for this recording based only on the generated summary.
            Return only the title, with no quotes, markdown, prefix, or explanation.
            Use 3 to 7 words. Be specific.
            """,
            "user_notes": "",
            "transcript": summary
        ]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        let input = String(data: data, encoding: .utf8) ?? "{}"
        let rawTitle = try await runEnv(arguments: arguments, standardInput: input)
        return cleanGeneratedTitle(rawTitle)
    }

    func answerQuestion(question: String, context: String, settings: AppSettings) async throws -> String {
        let script = try scriptURL(named: "ask.py")
        let arguments = [
            settings.pythonExecutable,
            script.path,
            "--model", settings.llmModel,
            "--max-tokens", "700"
        ]

        let payload: [String: String] = [
            "question": question,
            "context": context
        ]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        let input = String(data: data, encoding: .utf8) ?? "{}"

        return try await runEnv(arguments: arguments, standardInput: input)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func scriptURL(named name: String) throws -> URL {
        let fileManager = FileManager.default
        var candidates: [URL] = []

        if let resourceURL = Bundle.main.resourceURL {
            candidates.append(resourceURL.appendingPathComponent("Scripts").appendingPathComponent(name))
        }

        candidates.append(URL(fileURLWithPath: fileManager.currentDirectoryPath)
            .appendingPathComponent("Scripts")
            .appendingPathComponent(name))

        if let scriptDirectory = ProcessInfo.processInfo.environment["LOCALSCRIBE_SCRIPT_DIR"] {
            candidates.append(URL(fileURLWithPath: scriptDirectory).appendingPathComponent(name))
        }

        if let found = candidates.first(where: { fileManager.fileExists(atPath: $0.path) }) {
            return found
        }

        throw LocalScribeError.scriptMissing(name)
    }

    private func runEnv(arguments: [String], standardInput: String? = nil) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = arguments
            process.environment = Self.processEnvironment()

            let outputPipe = Pipe()
            let errorPipe = Pipe()
            process.standardOutput = outputPipe
            process.standardError = errorPipe

            let inputPipe: Pipe?
            if standardInput != nil {
                let pipe = Pipe()
                process.standardInput = pipe
                inputPipe = pipe
            } else {
                inputPipe = nil
            }

            try process.run()

            if let standardInput {
                inputPipe?.fileHandleForWriting.write(Data(standardInput.utf8))
                try? inputPipe?.fileHandleForWriting.close()
            }

            let outputData = outputPipe.fileHandleForReading.readDataToEndOfFile()
            let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()

            let output = String(data: outputData, encoding: .utf8) ?? ""
            let error = String(data: errorData, encoding: .utf8) ?? ""

            guard process.terminationStatus == 0 else {
                let message = error.trimmingCharacters(in: .whitespacesAndNewlines)
                throw LocalScribeError.processFailed(message.isEmpty ? output : message)
            }

            return output
        }.value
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

    private func cleanGeneratedTitle(_ title: String) -> String {
        var cleaned = title
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"^#+\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"^[-*]\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"^(Title|Recording Title):\s*"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'`*_ \n\t"))

        if let firstLine = cleaned.split(whereSeparator: \.isNewline).first {
            cleaned = String(firstLine).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        if cleaned.count > 70 {
            cleaned = String(cleaned.prefix(70)).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        return cleaned.trimmingCharacters(in: CharacterSet(charactersIn: ".:;- "))
    }
}

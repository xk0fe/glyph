import Foundation

enum LiveCaptionSource: Sendable {
    case microphone
    case systemAudio
    case mixed
}

struct LiveCaptionAudioChunk: Sendable {
    let index: Int
    let source: LiveCaptionSource
    let microphoneURL: URL?
    let systemAudioURL: URL?
    let mixedURL: URL
}

enum AudioMixer {
    static func mix(microphoneURL: URL?, systemAudioURL: URL?, outputURL: URL) async throws {
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: outputURL)

        let microphoneExists = microphoneURL.map { fileManager.fileExists(atPath: $0.path) } ?? false
        let systemExists = systemAudioURL.map { fileManager.fileExists(atPath: $0.path) } ?? false

        switch (microphoneExists, systemExists) {
        case (true, true):
            guard let microphoneURL, let systemAudioURL else { return }
            try await runFFmpeg(arguments: [
                "-y",
                "-i", microphoneURL.path,
                "-i", systemAudioURL.path,
                "-filter_complex", "[0:a][1:a]amix=inputs=2:duration=longest:normalize=0,aresample=async=1:first_pts=0[a]",
                "-map", "[a]",
                "-c:a", "aac",
                "-b:a", "160k",
                outputURL.path
            ])
        case (true, false):
            guard let microphoneURL else { return }
            try await copyOrTranscodeAudio(inputURL: microphoneURL, outputURL: outputURL)
        case (false, true):
            guard let systemAudioURL else { return }
            try await copyOrTranscodeAudio(inputURL: systemAudioURL, outputURL: outputURL)
        case (false, false):
            throw LocalScribeError.processFailed("No microphone or system audio was captured.")
        }
    }

    private static func runFFmpeg(arguments: [String]) async throws {
        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            if let ffmpegURL = ffmpegExecutableURL() {
                process.executableURL = ffmpegURL
                process.arguments = arguments
            } else {
                process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
                process.arguments = ["ffmpeg"] + arguments
            }

            let errorPipe = Pipe()
            process.standardError = errorPipe
            process.standardOutput = Pipe()

            try process.run()
            let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()

            guard process.terminationStatus == 0 else {
                let error = String(data: errorData, encoding: .utf8) ?? "ffmpeg failed."
                throw LocalScribeError.processFailed(error.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }.value
    }

    private static func copyOrTranscodeAudio(inputURL: URL, outputURL: URL) async throws {
        if inputURL.pathExtension.lowercased() == outputURL.pathExtension.lowercased() {
            try FileManager.default.copyItem(at: inputURL, to: outputURL)
        } else {
            try await runFFmpeg(arguments: [
                "-y",
                "-i", inputURL.path,
                "-c:a", "aac",
                "-b:a", "160k",
                outputURL.path
            ])
        }
    }

    private static func ffmpegExecutableURL() -> URL? {
        let fileManager = FileManager.default
        let candidates = [
            "/opt/homebrew/bin/ffmpeg",
            "/usr/local/bin/ffmpeg",
            "/usr/bin/ffmpeg"
        ]

        return candidates
            .map { URL(fileURLWithPath: $0) }
            .first { fileManager.isExecutableFile(atPath: $0.path) }
    }
}

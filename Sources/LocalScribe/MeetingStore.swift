import AppKit
import AVFoundation
import Foundation
import UniformTypeIdentifiers

@MainActor
final class MeetingStore: ObservableObject {
    @Published var sessions: [MeetingSession] = []
    @Published var selectedSessionID: MeetingSession.ID?
    @Published var settings = AppSettings()
    @Published var status: AppStatus = .idle
    @Published var liveCaptionText = ""
    @Published var liveCaptionLines: [LiveCaptionLine] = []
    @Published var audioActivityLevel: Double = 0
    @Published private(set) var summarizingSessionID: MeetingSession.ID?
    @Published private(set) var askingSessionID: MeetingSession.ID?

    private let audioRecorder = AudioRecorder()
    private let mlxService = MLXService()
    private let liveWhisperTranscriber = LiveWhisperTranscriber()
    private var activeRecordingURL: URL?
    private var activeRecordingSessionID: MeetingSession.ID?
    private var liveCaptionTail: Task<Void, Never>?
    private var liveCaptionSessionID = UUID()

    private let appDirectory: URL
    private let sessionsURL: URL
    private let settingsURL: URL
    let recordingsDirectory: URL

    var selectedSession: MeetingSession? {
        guard let selectedSessionID else { return nil }
        return sessions.first { $0.id == selectedSessionID }
    }

    var templates: [PromptTemplate] {
        PromptTemplate.templates + settings.customTemplates
    }

    var selectedTemplate: PromptTemplate {
        template(id: settings.selectedPromptID)
    }

    var isBusy: Bool {
        switch status {
        case .idle, .failed:
            return false
        case .recording, .transcribing, .summarizing:
            return true
        }
    }

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        appDirectory = support.appendingPathComponent("LocalScribe", isDirectory: true)
        sessionsURL = appDirectory.appendingPathComponent("sessions.json")
        settingsURL = appDirectory.appendingPathComponent("settings.json")
        recordingsDirectory = appDirectory.appendingPathComponent("Recordings", isDirectory: true)
        load()
        Task {
            await recoverOrphanRecordings()
        }
    }

    @discardableResult
    func createSession() -> MeetingSession.ID {
        let session = MeetingSession(title: defaultTitle())
        sessions.insert(session, at: 0)
        selectedSessionID = session.id
        persist()
        return session.id
    }

    func deleteSelectedSession() {
        guard let selectedSessionID else { return }
        sessions.removeAll { $0.id == selectedSessionID }
        self.selectedSessionID = sessions.first?.id
        persist()
    }

    func updateSelected(_ transform: (inout MeetingSession) -> Void) {
        guard let selectedSessionID,
              let index = sessions.firstIndex(where: { $0.id == selectedSessionID }) else {
            return
        }
        transform(&sessions[index])
        sessions[index].updatedAt = Date()
        persist()
    }

    func updateSession(id: MeetingSession.ID, _ transform: (inout MeetingSession) -> Void) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else {
            return
        }
        transform(&sessions[index])
        sessions[index].updatedAt = Date()
        persist()
    }

    func setTitle(_ title: String) {
        updateSelected {
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            $0.title = trimmed.isEmpty ? "Untitled Meeting" : title
            $0.titleEditedByUser = !trimmed.isEmpty
        }
    }

    func setTitle(_ title: String, for sessionID: MeetingSession.ID) {
        updateSession(id: sessionID) {
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            $0.title = trimmed.isEmpty ? "Untitled Meeting" : title
            $0.titleEditedByUser = !trimmed.isEmpty
        }
    }

    func setTranscript(_ transcript: String) {
        updateSelected { $0.transcript = transcript }
    }

    func setNotes(_ notes: String) {
        updateSelected { $0.notes = notes }
    }

    func setUserNotes(_ userNotes: String) {
        updateSelected { $0.userNotes = userNotes }
    }

    func setUserNotes(_ userNotes: String, for sessionID: MeetingSession.ID) {
        updateSession(id: sessionID) { $0.userNotes = userNotes }
    }

    func selectPrompt(_ prompt: PromptTemplate) {
        settings.selectedPromptID = prompt.id
        persistSettings()
    }

    func template(id: String) -> PromptTemplate {
        templates.first { $0.id == id } ?? PromptTemplate.defaultPrompt
    }

    func createTemplate() -> PromptTemplate {
        let template = PromptTemplate(
            name: "Untitled template",
            subtitle: "Custom note template",
            icon: "📝",
            meetingContext: "",
            sections: [
                PromptSection(
                    title: "Introduction",
                    instructions: "Include any note-worthy points from the small talk at the beginning of the meeting."
                )
            ]
        )
        settings.customTemplates.insert(template, at: 0)
        settings.selectedPromptID = template.id
        persistSettings()
        return template
    }

    func updateTemplate(_ template: PromptTemplate) {
        guard !template.isBuiltIn,
              let index = settings.customTemplates.firstIndex(where: { $0.id == template.id }) else {
            return
        }
        settings.customTemplates[index] = template
        persistSettings()
    }

    func deleteTemplate(id: PromptTemplate.ID) {
        settings.customTemplates.removeAll { $0.id == id }
        if settings.selectedPromptID == id {
            settings.selectedPromptID = PromptTemplate.defaultPrompt.id
        }
        persistSettings()
    }

    func startRecording() {
        Task {
            do {
                liveCaptionText = ""
                liveCaptionLines = []
                audioActivityLevel = 0
                let captionSessionID = UUID()
                liveCaptionSessionID = captionSessionID

                try await audioRecorder.preflightCapturePermissions()

                activeRecordingURL = try await audioRecorder.start(
                    recordingsDirectory: recordingsDirectory,
                    onLiveCaptionChunk: { [weak self] chunk in
                        Task { @MainActor [weak self] in
                            self?.enqueueLiveCaptionChunk(chunk, sessionID: captionSessionID)
                        }
                    },
                    onAudioLevel: { [weak self] level in
                        Task { @MainActor [weak self] in
                            self?.setAudioActivityLevel(level)
                        }
                    }
                )
                activeRecordingSessionID = createSession()
                status = .recording
            } catch {
                audioActivityLevel = 0
                status = .failed(error.localizedDescription)
            }
        }
    }

    func stopRecordingAndTranscribe() {
        guard status == .recording else { return }
        status = .transcribing
        audioActivityLevel = 0
        liveCaptionSessionID = UUID()
        liveCaptionTail?.cancel()
        liveCaptionTail = nil
        Task {
            await liveWhisperTranscriber.stop()
        }

        Task {
            do {
                guard let url = try await audioRecorder.stop() ?? activeRecordingURL else {
                    status = .failed("No recording file was created.")
                    return
                }
                activeRecordingURL = nil
                guard let sessionID = activeRecordingSessionID else {
                    status = .failed(LocalScribeError.noActiveSession.localizedDescription)
                    return
                }
                updateSession(id: sessionID) {
                    $0.audioPath = settings.keepAudioRecordings ? url.path : nil
                }
                activeRecordingSessionID = nil
                transcribe(
                    audioURL: url,
                    sessionID: sessionID,
                    autoSummarize: true,
                    keepAudio: settings.keepAudioRecordings
                )
            } catch {
                activeRecordingURL = nil
                activeRecordingSessionID = nil
                audioActivityLevel = 0
                status = .failed(error.localizedDescription)
            }
        }
    }

    private func setAudioActivityLevel(_ level: Double) {
        guard status == .recording else { return }
        let clamped = min(max(level, 0), 1)
        audioActivityLevel = max(clamped, audioActivityLevel * 0.72)
    }

    private func enqueueLiveCaptionChunk(_ chunk: LiveCaptionAudioChunk, sessionID: UUID) {
        guard sessionID == liveCaptionSessionID else {
            cleanupLiveCaptionChunk(chunk)
            return
        }

        let previous = liveCaptionTail
        liveCaptionTail = Task { [weak self] in
            await previous?.value
            await self?.processLiveCaptionChunk(chunk, sessionID: sessionID)
        }
    }

    private func processLiveCaptionChunk(_ chunk: LiveCaptionAudioChunk, sessionID: UUID) async {
        guard sessionID == liveCaptionSessionID else {
            cleanupLiveCaptionChunk(chunk)
            return
        }

        do {
            try await AudioMixer.mix(
                microphoneURL: chunk.microphoneURL,
                systemAudioURL: chunk.systemAudioURL,
                outputURL: chunk.mixedURL
            )

            let script = try mlxService.scriptURL(named: "live_transcribe.py")
            let text = try await liveWhisperTranscriber.transcribe(
                audioURL: chunk.mixedURL,
                settings: settings,
                scriptURL: script
            )

            guard sessionID == liveCaptionSessionID else {
                cleanupLiveCaptionChunk(chunk)
                return
            }

            if !text.isEmpty {
                appendLiveCaption(text, source: chunk.source)
            }
        } catch {
            if sessionID == liveCaptionSessionID {
                status = .failed(error.localizedDescription)
            }
        }

        cleanupLiveCaptionChunk(chunk)
    }

    private func appendLiveCaption(_ text: String, source: LiveCaptionSource) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if shouldDropLiveCaption(trimmed, source: source) {
            return
        }
        let speaker = speakerName(for: source)
        let transcriptLine = "\(speaker): \(trimmed)"

        liveCaptionLines.append(
            LiveCaptionLine(
                speaker: speaker,
                text: trimmed,
                isUser: source == .microphone
            )
        )

        if liveCaptionText.isEmpty {
            liveCaptionText = transcriptLine
        } else {
            liveCaptionText += "\n\(transcriptLine)"
        }

        guard let activeRecordingSessionID else { return }
        updateSession(id: activeRecordingSessionID) {
            if $0.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                $0.transcript = transcriptLine
            } else {
                $0.transcript += "\n\(transcriptLine)"
            }
        }
    }

    private func shouldDropLiveCaption(_ text: String, source: LiveCaptionSource) -> Bool {
        guard source == .microphone else { return false }
        let normalized = text
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            .lowercased()
        return ["you", "you you"].contains(normalized)
    }

    private func speakerName(for source: LiveCaptionSource) -> String {
        switch source {
        case .microphone:
            return "You"
        case .systemAudio:
            return "Computer"
        case .mixed:
            return "Mixed"
        }
    }

    private func cleanupLiveCaptionChunk(_ chunk: LiveCaptionAudioChunk) {
        if let microphoneURL = chunk.microphoneURL {
            try? FileManager.default.removeItem(at: microphoneURL)
        }
        if let systemAudioURL = chunk.systemAudioURL {
            try? FileManager.default.removeItem(at: systemAudioURL)
        }
        try? FileManager.default.removeItem(at: chunk.mixedURL)
    }

    func importAudio(url: URL) {
        if selectedSessionID == nil {
            createSession()
        }
        transcribe(audioURL: url)
    }

    func transcribeExistingRecording() {
        guard let selectedSessionID else {
            status = .failed(LocalScribeError.noActiveSession.localizedDescription)
            return
        }
        transcribeExistingRecording(sessionID: selectedSessionID)
    }

    func transcribeExistingRecording(sessionID: MeetingSession.ID) {
        guard let session = sessions.first(where: { $0.id == sessionID }),
              let path = session.audioPath else {
            status = .failed("This meeting does not have a recording attached.")
            return
        }
        transcribe(audioURL: URL(fileURLWithPath: path), sessionID: sessionID)
    }

    func summarizeSelected() {
        generateSelected(using: selectedTemplate)
    }

    func generateSelected(using prompt: PromptTemplate) {
        guard let selectedSession else {
            status = .failed(LocalScribeError.noActiveSession.localizedDescription)
            return
        }
        generateSession(id: selectedSession.id, using: prompt)
    }

    func generateSession(id sessionID: MeetingSession.ID, using prompt: PromptTemplate) {
        guard let session = sessions.first(where: { $0.id == sessionID }) else {
            status = .failed(LocalScribeError.noActiveSession.localizedDescription)
            return
        }

        let transcript = session.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !transcript.isEmpty else {
            status = .failed("Add or transcribe a transcript before generating notes.")
            return
        }
        let userNotes = session.userNotes

        status = .summarizing
        summarizingSessionID = sessionID
        Task {
            do {
                let notes = try await mlxService.summarize(
                    transcript: transcript,
                    userNotes: userNotes,
                    prompt: prompt,
                    settings: settings
                )
                let generatedTitle: String?
                if sessions.first(where: { $0.id == sessionID })?.titleEditedByUser == false {
                    generatedTitle = try? await mlxService.generateTitle(summary: notes, settings: settings)
                } else {
                    generatedTitle = nil
                }

                updateSession(id: sessionID) {
                    $0.notes = notes
                    $0.lastPromptID = prompt.id
                    if !$0.titleEditedByUser,
                       let generatedTitle,
                       !generatedTitle.isEmpty {
                        $0.title = generatedTitle
                    }
                }
                selectPrompt(prompt)
                if summarizingSessionID == sessionID {
                    summarizingSessionID = nil
                }
                status = .idle
            } catch {
                if summarizingSessionID == sessionID {
                    summarizingSessionID = nil
                }
                status = .failed(error.localizedDescription)
            }
        }
    }

    func askQuestion(sessionID: MeetingSession.ID, question rawQuestion: String, scope: MeetingChatScope) {
        let question = rawQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        guard sessions.contains(where: { $0.id == sessionID }) else {
            status = .failed(LocalScribeError.noActiveSession.localizedDescription)
            return
        }

        let context = chatContext(for: sessionID, scope: scope)
        guard !context.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            status = .failed("There is no transcript, notes, or summary to ask about yet.")
            return
        }

        updateSession(id: sessionID) {
            $0.chatMessages.append(
                MeetingChatMessage(role: .user, text: question, scope: scope)
            )
        }

        askingSessionID = sessionID
        Task {
            do {
                let answer = try await mlxService.answerQuestion(
                    question: question,
                    context: context,
                    settings: settings
                )
                updateSession(id: sessionID) {
                    $0.chatMessages.append(
                        MeetingChatMessage(
                            role: .assistant,
                            text: answer.isEmpty ? "Nothing relevant was captured in the recordings." : answer,
                            scope: scope
                        )
                    )
                }
                if askingSessionID == sessionID {
                    askingSessionID = nil
                }
            } catch {
                updateSession(id: sessionID) {
                    $0.chatMessages.append(
                        MeetingChatMessage(
                            role: .assistant,
                            text: "I could not answer that: \(error.localizedDescription)",
                            scope: scope
                        )
                    )
                }
                if askingSessionID == sessionID {
                    askingSessionID = nil
                }
            }
        }
    }

    private func chatContext(for sessionID: MeetingSession.ID, scope: MeetingChatScope) -> String {
        let sourceSessions: [MeetingSession]
        switch scope {
        case .current:
            sourceSessions = sessions.filter { $0.id == sessionID }
        case .all:
            sourceSessions = sessions
        }

        var remainingBudget = 34_000
        var sections: [String] = []

        for session in sourceSessions {
            guard remainingBudget > 0 else { break }
            let section = recordingContextSection(for: session, budget: min(remainingBudget, scope == .current ? 34_000 : 7_000))
            guard !section.isEmpty else { continue }
            sections.append(section)
            remainingBudget -= section.count
        }

        return sections.joined(separator: "\n\n---\n\n")
    }

    private func recordingContextSection(for session: MeetingSession, budget: Int) -> String {
        var parts: [String] = [
            "Title: \(session.title)",
            "Date: \(session.createdAt.formatted(date: .abbreviated, time: .shortened))"
        ]

        let summary = session.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !summary.isEmpty {
            parts.append("Generated notes:\n\(summary)")
        }

        let userNotes = session.userNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !userNotes.isEmpty {
            parts.append("User notes:\n\(userNotes)")
        }

        let transcript = session.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        if !transcript.isEmpty {
            parts.append("Transcript:\n\(transcript)")
        }

        guard parts.count > 2 else { return "" }
        return String(parts.joined(separator: "\n\n").prefix(budget))
    }

    func revealRecordingInFinder() {
        guard let path = selectedSession?.audioPath else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    func persistSettings() {
        persist()
    }

    func openSystemAudioSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture") {
            NSWorkspace.shared.open(url)
        } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security") {
            NSWorkspace.shared.open(url)
        }
    }

    private func transcribe(
        audioURL: URL,
        sessionID explicitSessionID: MeetingSession.ID? = nil,
        autoSummarize: Bool = false,
        keepAudio: Bool = true
    ) {
        guard let sessionID = explicitSessionID ?? selectedSessionID else {
            status = .failed(LocalScribeError.noActiveSession.localizedDescription)
            return
        }

        status = .transcribing
        Task {
            do {
                let text = try await mlxService.transcribe(audioURL: audioURL, settings: settings)
                updateSession(id: sessionID) {
                    $0.audioPath = keepAudio ? audioURL.path : nil
                    $0.transcript = text
                    if $0.title == "Untitled Meeting" {
                        $0.title = defaultTitle()
                    }
                }
                if !keepAudio {
                    try? FileManager.default.removeItem(at: audioURL)
                }
                if autoSummarize {
                    generateSession(id: sessionID, using: selectedTemplate)
                } else {
                    status = .idle
                }
            } catch {
                if !keepAudio {
                    try? FileManager.default.removeItem(at: audioURL)
                }
                status = .failed(error.localizedDescription)
            }
        }
    }

    private func load() {
        do {
            try FileManager.default.createDirectory(at: appDirectory, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: sessionsURL.path) {
                let data = try Data(contentsOf: sessionsURL)
                sessions = try JSONDecoder().decode([MeetingSession].self, from: data)
            }
            if FileManager.default.fileExists(atPath: settingsURL.path) {
                let data = try Data(contentsOf: settingsURL)
                settings = try JSONDecoder().decode(AppSettings.self, from: data)
            }
        } catch {
            status = .failed("Could not load saved data: \(error.localizedDescription)")
        }

        pruneEmptyPlaceholders()

        selectedSessionID = sessions.first?.id
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(at: appDirectory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(sessions).write(to: sessionsURL)
            try encoder.encode(settings).write(to: settingsURL)
        } catch {
            status = .failed("Could not save data: \(error.localizedDescription)")
        }
    }

    private func defaultTitle() -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return "Meeting \(formatter.string(from: Date()))"
    }

    private func pruneEmptyPlaceholders() {
        sessions.removeAll { session in
            isEmptyPlaceholder(session)
        }
    }

    private func removeSessionIfEmpty(_ id: MeetingSession.ID) {
        guard let session = sessions.first(where: { $0.id == id }),
              isEmptyPlaceholder(session) else {
            return
        }

        sessions.removeAll { $0.id == id }
        selectedSessionID = sessions.first?.id
        persist()
    }

    private func isEmptyPlaceholder(_ session: MeetingSession) -> Bool {
        session.audioPath == nil
        && session.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && session.userNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && session.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && (session.title.hasPrefix("Meeting ") || session.title == "Untitled Meeting")
    }

    private func recoverOrphanRecordings() async {
        do {
            try FileManager.default.createDirectory(at: recordingsDirectory, withIntermediateDirectories: true)
            var didChange = false
            let existingPaths = Set(sessions.compactMap { $0.audioPath }.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
            let files = try FileManager.default.contentsOfDirectory(
                at: recordingsDirectory,
                includingPropertiesForKeys: [.creationDateKey],
                options: [.skipsHiddenFiles]
            )
            let topLevelAudio = files.filter { ["caf", "m4a"].contains($0.pathExtension.lowercased()) }

            for url in topLevelAudio where isFinalRecording(url) && !existingPaths.contains(url.standardizedFileURL.path) {
                guard hasUsableAudio(url) else { continue }
                sessions.insert(recoveredSession(for: url), at: 0)
                didChange = true
            }

            let grouped = Dictionary(grouping: topLevelAudio.filter { isTemporaryTrack($0) }) { temporaryRecordingBase($0) }
            for (base, urls) in grouped {
                let finalURL = recordingsDirectory.appendingPathComponent("\(base).m4a")
                let finalPath = finalURL.standardizedFileURL.path
                if existingPaths.contains(finalPath) || sessions.contains(where: { $0.audioPath == finalPath }) {
                    continue
                }

                let microphoneURL = urls.first { $0.lastPathComponent.hasSuffix("-microphone.m4a") }
                let systemURL = urls.first {
                    $0.lastPathComponent.hasSuffix("-system.m4a")
                    || $0.lastPathComponent.hasSuffix("-system.caf")
                }
                let validMicrophoneURL = microphoneURL.flatMap { hasUsableAudio($0) ? $0 : nil }
                let validSystemURL = systemURL.flatMap { hasUsableAudio($0) ? $0 : nil }

                guard validMicrophoneURL != nil || validSystemURL != nil else { continue }

                do {
                    try await AudioMixer.mix(
                        microphoneURL: validMicrophoneURL,
                        systemAudioURL: validSystemURL,
                        outputURL: finalURL
                    )
                    if hasUsableAudio(finalURL) {
                        sessions.insert(recoveredSession(for: finalURL), at: 0)
                        didChange = true
                    }
                } catch {
                    let fallbackURL = validMicrophoneURL ?? validSystemURL
                    if let fallbackURL, hasUsableAudio(fallbackURL) {
                        sessions.insert(recoveredSession(for: fallbackURL), at: 0)
                        didChange = true
                    }
                }
            }

            if didChange {
                sessions.sort { $0.createdAt > $1.createdAt }
                selectedSessionID = sessions.first?.id
                persist()
            }
        } catch {
            status = .failed("Could not recover recordings: \(error.localizedDescription)")
        }
    }

    private func recoveredSession(for audioURL: URL) -> MeetingSession {
        let createdAt = recordingDate(for: audioURL)
        return MeetingSession(
            title: recoveredTitle(for: createdAt),
            createdAt: createdAt,
            updatedAt: createdAt,
            audioPath: audioURL.path
        )
    }

    private func recoveredTitle(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return "Recording \(formatter.string(from: date))"
    }

    private func recordingDate(for url: URL) -> Date {
        if let parsed = parseRecordingDate(from: url.lastPathComponent) {
            return parsed
        }

        let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        return values?.creationDate ?? values?.contentModificationDate ?? Date()
    }

    private func parseRecordingDate(from fileName: String) -> Date? {
        guard let range = fileName.range(of: #"meeting-\d{4}-\d{2}-\d{2}T\d{2}-\d{2}-\d{2}Z"#, options: .regularExpression) else {
            return nil
        }

        var stamp = String(fileName[range])
        stamp.removeFirst("meeting-".count)
        stamp = stamp.replacingOccurrences(of: #"T(\d{2})-(\d{2})-(\d{2})Z"#, with: "T$1:$2:$3Z", options: .regularExpression)
        return ISO8601DateFormatter().date(from: stamp)
    }

    private func isFinalRecording(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        return name.hasPrefix("meeting-")
        && url.pathExtension.lowercased() == "m4a"
        && !name.hasSuffix("-microphone.m4a")
        && !name.hasSuffix("-system.m4a")
        && !name.hasSuffix("-system.caf")
    }

    private func isTemporaryTrack(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        return name.hasPrefix("meeting-")
        && (
            name.hasSuffix("-microphone.m4a")
            || name.hasSuffix("-system.m4a")
            || name.hasSuffix("-system.caf")
        )
    }

    private func temporaryRecordingBase(_ url: URL) -> String {
        url.deletingPathExtension()
            .lastPathComponent
            .replacingOccurrences(of: "-microphone", with: "")
            .replacingOccurrences(of: "-system", with: "")
    }

    private func hasUsableAudio(_ url: URL) -> Bool {
        let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard fileSize > 1024 else {
            return false
        }

        let asset = AVURLAsset(url: url)
        return !asset.tracks(withMediaType: .audio).isEmpty
    }
}

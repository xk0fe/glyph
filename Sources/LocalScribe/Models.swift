import Foundation

struct MeetingSession: Identifiable, Codable, Equatable {
    var id: UUID
    var title: String
    var createdAt: Date
    var updatedAt: Date
    var transcript: String
    var userNotes: String
    var notes: String
    var lastPromptID: String?
    var audioPath: String?
    var titleEditedByUser: Bool
    var chatMessages: [MeetingChatMessage]

    init(
        id: UUID = UUID(),
        title: String = "Untitled Meeting",
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        transcript: String = "",
        userNotes: String = "",
        notes: String = "",
        lastPromptID: String? = nil,
        audioPath: String? = nil,
        titleEditedByUser: Bool = false,
        chatMessages: [MeetingChatMessage] = []
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.transcript = transcript
        self.userNotes = userNotes
        self.notes = notes
        self.lastPromptID = lastPromptID
        self.audioPath = audioPath
        self.titleEditedByUser = titleEditedByUser
        self.chatMessages = chatMessages
    }

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case createdAt
        case updatedAt
        case transcript
        case userNotes
        case notes
        case lastPromptID
        case audioPath
        case titleEditedByUser
        case chatMessages
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? "Untitled Meeting"
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
        transcript = try container.decodeIfPresent(String.self, forKey: .transcript) ?? ""
        userNotes = try container.decodeIfPresent(String.self, forKey: .userNotes) ?? ""
        notes = try container.decodeIfPresent(String.self, forKey: .notes) ?? ""
        lastPromptID = try container.decodeIfPresent(String.self, forKey: .lastPromptID)
        audioPath = try container.decodeIfPresent(String.self, forKey: .audioPath)
        titleEditedByUser = try container.decodeIfPresent(Bool.self, forKey: .titleEditedByUser)
            ?? MeetingSession.looksUserEditedTitle(title)
        chatMessages = try container.decodeIfPresent([MeetingChatMessage].self, forKey: .chatMessages) ?? []
    }

    private static func looksUserEditedTitle(_ title: String) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if trimmed == "Untitled Meeting" { return false }
        if trimmed.hasPrefix("Meeting ") { return false }
        if trimmed.hasPrefix("Recording ") { return false }
        return true
    }
}

struct MeetingChatMessage: Identifiable, Codable, Equatable {
    enum Role: String, Codable {
        case user
        case assistant
    }

    var id: UUID
    var role: Role
    var text: String
    var createdAt: Date
    var scope: MeetingChatScope

    init(
        id: UUID = UUID(),
        role: Role,
        text: String,
        createdAt: Date = Date(),
        scope: MeetingChatScope
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.createdAt = createdAt
        self.scope = scope
    }
}

enum MeetingChatScope: String, CaseIterable, Codable, Equatable {
    case current
    case all

    var title: String {
        switch self {
        case .current:
            return "Current recording"
        case .all:
            return "All recordings"
        }
    }
}

struct AppSettings: Codable, Equatable {
    static let defaultLiveWhisperModel = "mlx-community/whisper-tiny"
    static let defaultFinalWhisperModel = "mlx-community/whisper-small"

    var whisperModel: String = AppSettings.defaultLiveWhisperModel
    var liveWhisperModel: String = AppSettings.defaultLiveWhisperModel
    var finalWhisperModel: String = AppSettings.defaultFinalWhisperModel
    var llmModel: String = "mlx-community/Llama-3.2-3B-Instruct-4bit"
    var pythonExecutable: String = "/Users/k0fe/Documents/Home/ProgrammingProjects/macos/transcriber/.venv/bin/python"
    var language: String = "auto"
    var summaryTokenLimit: Int = 900
    var selectedPromptID: String = PromptTemplate.defaultPrompt.id
    var keepAudioRecordings: Bool = false
    var customTemplates: [PromptTemplate] = []

    enum CodingKeys: String, CodingKey {
        case whisperModel
        case liveWhisperModel
        case finalWhisperModel
        case llmModel
        case pythonExecutable
        case language
        case summaryTokenLimit
        case selectedPromptID
        case keepAudioRecordings
        case customTemplates
    }

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let legacyWhisperModel = try container.decodeIfPresent(String.self, forKey: .whisperModel) ?? AppSettings.defaultLiveWhisperModel
        let legacyLooksTiny = legacyWhisperModel.localizedCaseInsensitiveContains("tiny")

        whisperModel = legacyWhisperModel
        liveWhisperModel = try container.decodeIfPresent(String.self, forKey: .liveWhisperModel)
            ?? (legacyLooksTiny ? legacyWhisperModel : AppSettings.defaultLiveWhisperModel)
        finalWhisperModel = try container.decodeIfPresent(String.self, forKey: .finalWhisperModel)
            ?? (legacyLooksTiny ? AppSettings.defaultFinalWhisperModel : legacyWhisperModel)
        llmModel = try container.decodeIfPresent(String.self, forKey: .llmModel) ?? "mlx-community/Llama-3.2-3B-Instruct-4bit"
        pythonExecutable = try container.decodeIfPresent(String.self, forKey: .pythonExecutable) ?? "/Users/k0fe/Documents/Home/ProgrammingProjects/macos/transcriber/.venv/bin/python"
        language = try container.decodeIfPresent(String.self, forKey: .language) ?? "auto"
        summaryTokenLimit = try container.decodeIfPresent(Int.self, forKey: .summaryTokenLimit) ?? 900
        selectedPromptID = try container.decodeIfPresent(String.self, forKey: .selectedPromptID) ?? PromptTemplate.defaultPrompt.id
        keepAudioRecordings = try container.decodeIfPresent(Bool.self, forKey: .keepAudioRecordings) ?? false
        customTemplates = try container.decodeIfPresent([PromptTemplate].self, forKey: .customTemplates) ?? []
    }
}

struct PromptSection: Identifiable, Codable, Equatable {
    var id: UUID
    var title: String
    var instructions: String

    init(id: UUID = UUID(), title: String, instructions: String) {
        self.id = id
        self.title = title
        self.instructions = instructions
    }
}

struct PromptTemplate: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var subtitle: String
    var icon: String
    var meetingContext: String
    var sections: [PromptSection]
    var isBuiltIn: Bool

    var systemPrompt: String {
        let sectionInstructions = sections.map { section in
            "# \(section.title)\n\(section.instructions)"
        }.joined(separator: "\n\n")

        let contextLine = meetingContext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "No additional meeting context was provided."
            : meetingContext

        return """
        Transform the user's rough notes and transcript into polished notes using this template.
        Template context: \(contextLine)

        Return Markdown with exactly these sections, in this order:
        \(sectionInstructions)

        Preserve facts from the user's notes when they conflict with the transcript.
        Use "None captured." for empty sections. Never include placeholder text or bracketed fill-ins.
        Do not invent details that are not present in the transcript or the user's notes.
        Keep it concise, concrete, and useful.
        """
    }

    init(
        id: String = UUID().uuidString,
        name: String,
        subtitle: String,
        icon: String,
        meetingContext: String = "",
        sections: [PromptSection],
        isBuiltIn: Bool = false
    ) {
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.icon = icon
        self.meetingContext = meetingContext
        self.sections = sections
        self.isBuiltIn = isBuiltIn
    }

    static let templates: [PromptTemplate] = [
        PromptTemplate(
            id: "granola",
            name: "Meeting Notes",
            subtitle: "Summary, decisions, actions, follow-ups",
            icon: "📝",
            sections: [
                PromptSection(title: "Summary", instructions: "3 to 6 bullets with the important substance."),
                PromptSection(title: "Key Takeaways", instructions: "Concise bullets capturing the most useful points."),
                PromptSection(title: "Decisions", instructions: "Decisions made, or \"None captured.\""),
                PromptSection(title: "Action Items", instructions: "Owner-prefixed action items when owners are present. Use \"Unassigned\" when unclear."),
                PromptSection(title: "Follow-ups", instructions: "Questions, risks, or topics to revisit.")
            ],
            isBuiltIn: true
        ),
        PromptTemplate(
            id: "actions",
            name: "Action Plan",
            subtitle: "Owners, tasks, deadlines, blockers",
            icon: "✅",
            sections: [
                PromptSection(title: "Outcome", instructions: "The main result or objective from the call."),
                PromptSection(title: "Action Items", instructions: "Concrete tasks. Use \"Unassigned\" when no owner is clear."),
                PromptSection(title: "Owners", instructions: "People or teams responsible for follow-up."),
                PromptSection(title: "Deadlines", instructions: "Only dates explicitly mentioned in the transcript or notes."),
                PromptSection(title: "Risks", instructions: "Blockers, ambiguities, and dependencies.")
            ],
            isBuiltIn: true
        ),
        PromptTemplate(
            id: "product",
            name: "Product Feedback",
            subtitle: "Problems, requests, insights, opportunities",
            icon: "💡",
            sections: [
                PromptSection(title: "Customer Context", instructions: "Who the feedback came from and relevant context."),
                PromptSection(title: "Pain Points", instructions: "Problems explicitly described by participants."),
                PromptSection(title: "Feature Requests", instructions: "Requested product changes or capabilities."),
                PromptSection(title: "Evidence", instructions: "Quotes or concrete examples from the transcript."),
                PromptSection(title: "Opportunities", instructions: "Clearly label inferred opportunities."),
                PromptSection(title: "Follow-ups", instructions: "Next questions or research actions.")
            ],
            isBuiltIn: true
        ),
        PromptTemplate(
            id: "sales",
            name: "Sales Follow-up",
            subtitle: "Recap, pain, objections, next steps",
            icon: "💼",
            sections: [
                PromptSection(title: "Recap", instructions: "Short account summary grounded in the call."),
                PromptSection(title: "Customer Pain", instructions: "Pain points and business impact."),
                PromptSection(title: "Objections", instructions: "Concerns, blockers, and unanswered questions."),
                PromptSection(title: "Buying Signals", instructions: "Signals of urgency, budget, authority, or need."),
                PromptSection(title: "Next Steps", instructions: "Concrete follow-up actions."),
                PromptSection(title: "Follow-up Email Draft", instructions: "A short email grounded in the call.")
            ],
            isBuiltIn: true
        ),
        PromptTemplate(
            id: "standup",
            name: "Team Sync",
            subtitle: "Progress, blockers, decisions",
            icon: "🧍",
            sections: [
                PromptSection(title: "Progress", instructions: "What moved forward since the last sync."),
                PromptSection(title: "Blockers", instructions: "What is stuck, unclear, or waiting on someone."),
                PromptSection(title: "Decisions", instructions: "Decisions made, or \"None captured.\""),
                PromptSection(title: "Action Items", instructions: "Compact bullets with clear ownership where possible."),
                PromptSection(title: "Parking Lot", instructions: "Topics deferred for later.")
            ],
            isBuiltIn: true
        )
    ]

    static let defaultPrompt = templates[0]

    static func template(id: String) -> PromptTemplate {
        templates.first { $0.id == id } ?? defaultPrompt
    }
}

struct TranscriptResponse: Decodable {
    let text: String
}

struct LiveCaptionLine: Identifiable, Equatable {
    let id = UUID()
    let speaker: String
    let text: String
    let isUser: Bool
}

enum AppStatus: Equatable {
    case idle
    case recording
    case transcribing
    case summarizing
    case failed(String)

    var label: String {
        switch self {
        case .idle:
            return "Ready"
        case .recording:
            return "Recording microphone and Mac audio"
        case .transcribing:
            return "Transcribing with MLX Whisper"
        case .summarizing:
            return "Generating notes with MLX"
        case .failed(let message):
            return message
        }
    }
}

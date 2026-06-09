import SwiftUI
import UniformTypeIdentifiers

private enum GlyphStyle {
    static let accent = Color(red: 0.76, green: 0.32, blue: 0.02)
    static let accentDark = Color(red: 0.55, green: 0.23, blue: 0.02)
    static let sidebarSelection = Color(red: 0.76, green: 0.32, blue: 0.02).opacity(0.09)
    static let divider = Color.black.opacity(0.08)
}

private enum GlyphTypography {
    static let appTitle = Font.system(size: 28, weight: .bold, design: .rounded)
    static let meetingTitle = Font.system(size: 28, weight: .bold, design: .default)
    static let sectionHeader = Font.system(size: 15, weight: .semibold, design: .default)
    static let sidebarRowTitle = Font.system(size: 14, weight: .regular, design: .default)
    static let metadata = Font.system(size: 12, weight: .regular, design: .default)
    static let liveCaption = Font.system(size: 13, weight: .regular, design: .default)
}

private struct GlyphPressButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.975
    var pressedOpacity: Double = 0.82

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? pressedOpacity : 1)
            .animation(.interactiveSpring(response: 0.18, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

private struct GlyphHoverEffect: ViewModifier {
    @State private var isHovered = false
    var scale: CGFloat = 1.012

    func body(content: Content) -> some View {
        content
            .scaleEffect(isHovered ? scale : 1)
            .animation(.easeOut(duration: 0.14), value: isHovered)
            .onHover { isHovered = $0 }
    }
}

private extension View {
    func glyphHoverEffect(scale: CGFloat = 1.012) -> some View {
        modifier(GlyphHoverEffect(scale: scale))
    }
}

private struct TranscriptionLanguageOption: Identifiable {
    let id: String
    let name: String
    let detail: String

    static let options: [TranscriptionLanguageOption] = [
        .init(id: "auto", name: "Auto", detail: "Detect language"),
        .init(id: "en", name: "English", detail: "en"),
        .init(id: "ru", name: "Russian", detail: "ru"),
        .init(id: "es", name: "Spanish", detail: "es"),
        .init(id: "fr", name: "French", detail: "fr"),
        .init(id: "de", name: "German", detail: "de"),
        .init(id: "pt", name: "Portuguese", detail: "pt"),
        .init(id: "it", name: "Italian", detail: "it"),
        .init(id: "uk", name: "Ukrainian", detail: "uk"),
        .init(id: "zh", name: "Chinese", detail: "zh"),
        .init(id: "ja", name: "Japanese", detail: "ja"),
        .init(id: "ko", name: "Korean", detail: "ko")
    ]

    static func label(for id: String) -> String {
        options.first { $0.id == normalized(id) }?.name ?? id.uppercased()
    }

    static func normalized(_ id: String) -> String {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed.isEmpty ? "auto" : trimmed
    }
}

struct ContentView: View {
    @EnvironmentObject private var store: MeetingStore
    @State private var isImportingAudio = false
    @State private var searchText = ""

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
                .ignoresSafeArea()

            if store.status == .recording {
                RecordingCallView()
            } else {
                RecordedCallsView(
                    isImportingAudio: $isImportingAudio,
                    searchText: $searchText
                )
            }
        }
        .fileImporter(
            isPresented: $isImportingAudio,
            allowedContentTypes: [.audio, .movie],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                store.importAudio(url: url)
            }
        }
    }
}

struct RecordedCallsView: View {
    @EnvironmentObject private var store: MeetingStore
    @Binding var isImportingAudio: Bool
    @Binding var searchText: String

    private var filteredSessions: [MeetingSession] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return store.sessions }
        return store.sessions.filter {
            $0.title.localizedCaseInsensitiveContains(query)
            || $0.transcript.localizedCaseInsensitiveContains(query)
            || $0.notes.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if case .failed(let message) = store.status {
                RecordingErrorBanner(message: message)
            }

            HStack(spacing: 0) {
                Sidebar(
                    sessions: filteredSessions,
                    searchText: $searchText,
                    isImportingAudio: $isImportingAudio
                )
                .frame(width: 300)

                Divider()

                if let session = store.selectedSession {
                    CallDocumentView(session: session)
                        .id(session.id)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    EmptyDocumentView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }
}

struct RecordingErrorBanner: View {
    @EnvironmentObject private var store: MeetingStore
    let message: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(GlyphStyle.accent)

            Text(message)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(2)

            Spacer()

            Button("Open Settings") {
                store.openSystemAudioSettings()
            }
            .buttonStyle(.bordered)

            Button {
                store.status = .idle
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(GlyphStyle.accent.opacity(0.10))
        .overlay(alignment: .bottom) {
            Divider()
        }
    }
}

struct Sidebar: View {
    @EnvironmentObject private var store: MeetingStore
    let sessions: [MeetingSession]
    @Binding var searchText: String
    @Binding var isImportingAudio: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Text("𐦂")
                        .font(.system(size: 42, weight: .regular))
                        .foregroundStyle(GlyphStyle.accent)

                    Text("Glyph")
                        .font(GlyphTypography.appTitle)
                        .foregroundStyle(.primary)
                }

                SearchField(text: $searchText)

                Button {
                    store.startRecording()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "plus")
                            .font(.system(size: 18, weight: .medium))
                        Text("New recording")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(GlyphPressButtonStyle(scale: 0.985))
                .foregroundStyle(.white)
                .background(GlyphStyle.accent)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .glyphHoverEffect(scale: 1.01)
                .disabled(store.isBusy)
            }
            .padding(.horizontal, 22)
            .padding(.top, 18)
            .padding(.bottom, 26)

            Text("Recent")
                .font(GlyphTypography.sectionHeader)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 22)
                .padding(.bottom, 10)

            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(sessions) { session in
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                store.selectedSessionID = session.id
                            }
                        } label: {
                            SidebarCallRow(
                                session: session,
                                isSelected: store.selectedSessionID == session.id
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(GlyphPressButtonStyle(scale: 0.985, pressedOpacity: 0.90))
                        .glyphHoverEffect(scale: 1.006)
                    }
                }
                .padding(.horizontal, 14)
            }

            Spacer(minLength: 18)
        }
        .background(.ultraThinMaterial)
    }
}

struct SearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search", text: $text)
                .textFieldStyle(.plain)
            Text("⌘F")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12)
        .frame(height: 42)
        .background(Color(nsColor: .textBackgroundColor).opacity(0.72))
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(Color.black.opacity(0.07))
        )
    }
}

struct SidebarCallRow: View {
    let session: MeetingSession
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "calendar")
                .font(.system(size: 19))
                .foregroundStyle(isSelected ? GlyphStyle.accent : Color.secondary)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 4) {
                Text(session.title)
                    .font(GlyphTypography.sidebarRowTitle)
                    .lineLimit(1)
                Text(rowMetadata)
                    .font(GlyphTypography.metadata)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .background(isSelected ? GlyphStyle.sidebarSelection : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var rowMetadata: String {
        let date = session.createdAt.formatted(date: .abbreviated, time: .shortened)
        return "\(date)  ·  \(durationText)"
    }

    private var durationText: String {
        if session.audioPath != nil { return "Audio saved" }
        if !session.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Transcribed" }
        return "Draft"
    }
}

struct CallDocumentView: View {
    @EnvironmentObject private var store: MeetingStore
    let session: MeetingSession
    @State private var showPersonalNotes = false
    @State private var showTranscript = false
    @State private var isAskGlyphVisible = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 12) {
                    TextField(
                        "Call title",
                        text: Binding(
                            get: { store.sessions.first(where: { $0.id == session.id })?.title ?? session.title },
                            set: { store.setTitle($0, for: session.id) }
                        )
                    )
                    .font(GlyphTypography.meetingTitle)
                    .textFieldStyle(.plain)
                    .lineLimit(1)

                    Text(documentMetadata)
                        .font(GlyphTypography.metadata)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 24)

                DetailHeaderActions(
                    session: session,
                    isAskGlyphVisible: $isAskGlyphVisible
                )
            }
            .frame(maxWidth: 820, alignment: .leading)
            .padding(.horizontal, 56)
            .padding(.top, 18)
            .padding(.bottom, 30)
            .frame(maxWidth: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))

            HStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        AISummarySection(session: session, items: takeawayItems)

                        Divider()
                            .padding(.vertical, 30)

                        CollapsibleDocumentSection(
                            title: "Personal Notes",
                            isExpanded: $showPersonalNotes
                        ) {
                            UserNotesDocumentView(
                                text: Binding(
                                    get: { store.sessions.first(where: { $0.id == session.id })?.userNotes ?? session.userNotes },
                                    set: { store.setUserNotes($0, for: session.id) }
                                )
                            )
                            .padding(.top, 16)
                        }

                        Divider()
                            .padding(.vertical, 26)

                        CollapsibleDocumentSection(
                            title: "Transcript",
                            isExpanded: $showTranscript
                        ) {
                            TranscriptDocumentView(lines: transcriptLines)
                                .padding(.top, 16)
                        }
                        .padding(.bottom, 110)
                    }
                    .frame(maxWidth: 820, alignment: .leading)
                    .padding(.horizontal, 56)
                    .frame(maxWidth: .infinity)
                }
                .safeAreaInset(edge: .bottom) {
                    if session.audioPath != nil {
                        AudioPlayerBar(session: session)
                            .id(session.id)
                            .padding(.horizontal, 22)
                            .padding(.bottom, 22)
                    }
                }

                if isAskGlyphVisible {
                    Divider()

                    AskGlyphPanel(session: session)
                        .id(session.id)
                        .frame(width: 400)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.18), value: isAskGlyphVisible)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var documentMetadata: String {
        let date = session.createdAt.formatted(date: .abbreviated, time: .omitted)
        let time = session.createdAt.formatted(date: .omitted, time: .shortened)
        let state: String
        if session.audioPath != nil {
            state = "Audio saved"
        } else if !session.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            state = "Transcribed"
        } else {
            state = "Draft"
        }
        return "\(date)  ·  \(time)  ·  \(state)"
    }

    private var takeawayItems: [String] {
        let notes = session.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let extracted = MarkdownSections.bullets(afterHeading: "Key Takeaways", in: notes)
        if !extracted.isEmpty {
            return extracted
        }

        let decisions = MarkdownSections.bullets(afterHeading: "Decisions", in: notes)
        if !decisions.isEmpty {
            return decisions
        }

        let summaryBullets = MarkdownSections.bullets(afterHeading: "Summary", in: notes)
        return summaryBullets
    }

    private var transcriptLines: [TranscriptLine] {
        TranscriptLine.makeLines(from: session.transcript)
    }
}

struct DetailHeaderActions: View {
    @EnvironmentObject private var store: MeetingStore
    let session: MeetingSession
    @Binding var isAskGlyphVisible: Bool

    var body: some View {
        HStack(spacing: 10) {
            if session.audioPath != nil && session.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    store.transcribeExistingRecording(sessionID: session.id)
                } label: {
                    Label("Transcribe", systemImage: "waveform.badge.magnifyingglass")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .disabled(store.isBusy)
                .glyphHoverEffect(scale: 1.018)
            }

            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    isAskGlyphVisible.toggle()
                }
            } label: {
                Label(
                    isAskGlyphVisible ? "Hide chat" : "Show chat",
                    systemImage: isAskGlyphVisible ? "sidebar.right" : "text.bubble"
                )
            }
            .help(isAskGlyphVisible ? "Hide Ask Glyph" : "Show Ask Glyph")
            .glyphHoverEffect(scale: 1.018)
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
    }
}

struct AISummarySection: View {
    @EnvironmentObject private var store: MeetingStore
    let session: MeetingSession
    let items: [String]
    @State private var isShowingTemplates = false

    private var selectedPrompt: PromptTemplate {
        store.selectedTemplate
    }

    private var isGenerating: Bool {
        store.summarizingSessionID == session.id
    }

    private var hasGeneratedNotes: Bool {
        !session.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 12) {
                Text("AI Summary")
                    .font(GlyphTypography.sectionHeader)

                Spacer()

                Menu {
                    ForEach(store.templates) { prompt in
                        Button {
                            store.selectPrompt(prompt)
                        } label: {
                            if prompt.id == selectedPrompt.id {
                                Label("\(prompt.icon) \(prompt.name)", systemImage: "checkmark")
                            } else {
                                Text("\(prompt.icon) \(prompt.name)")
                            }
                        }
                    }
                    Divider()
                    Button {
                        isShowingTemplates = true
                    } label: {
                        Label("Manage templates", systemImage: "square.and.pencil")
                    }
                } label: {
                    Text("\(selectedPrompt.icon) \(selectedPrompt.name)")
                        .font(.system(size: 13, weight: .medium))
                }
                .menuStyle(.borderlessButton)
                .disabled(isGenerating || store.isBusy)
                .glyphHoverEffect(scale: 1.018)
                .sheet(isPresented: $isShowingTemplates) {
                    NoteTemplatesView()
                        .environmentObject(store)
                        .frame(width: 980, height: 680)
                }

                Button {
                    store.generateSession(id: session.id, using: selectedPrompt)
                } label: {
                    HStack(spacing: 8) {
                        if isGenerating {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: session.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "sparkles" : "arrow.clockwise")
                        }
                        Text(isGenerating ? "Generating" : buttonTitle)
                    }
                    .frame(height: 34)
                    .frame(minWidth: 112)
                }
                .buttonStyle(.bordered)
                .tint(GlyphStyle.accent)
                .disabled(isGenerating || store.isBusy || session.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .animation(.easeInOut(duration: 0.18), value: isGenerating)
                .glyphHoverEffect(scale: 1.018)
            }

            ZStack(alignment: .topLeading) {
                if isGenerating {
                    GeneratingSummaryPlaceholder()
                        .transition(.opacity.combined(with: .move(edge: .top)))
                } else if !hasGeneratedNotes {
                    AISummaryEmptyState(hasTranscript: !session.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .transition(.opacity)
                } else if items.isEmpty {
                    AISummaryFallbackText(text: summaryFallbackText)
                        .transition(.opacity)
                } else {
                    VStack(alignment: .leading, spacing: 20) {
                        ForEach(items.prefix(5), id: \.self) { item in
                            HStack(alignment: .top, spacing: 16) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(GlyphStyle.accent)
                                    .font(.system(size: 18))
                                    .padding(.top, 1)

                                Text(item)
                                    .font(.system(size: 16))
                                    .lineSpacing(4)
                            }
                        }
                    }
                    .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.22), value: isGenerating)
        }
    }

    private var buttonTitle: String {
        session.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Generate" : "Regenerate"
    }

    private var summaryFallbackText: String {
        let notes = session.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if let summary = MarkdownSections.summary(from: notes), !summary.isEmpty {
            return summary
        }
        return notes
    }
}

struct AISummaryEmptyState: View {
    let hasTranscript: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: hasTranscript ? "sparkles" : "waveform")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(GlyphStyle.accent)
                .frame(width: 34, height: 34)
                .background(GlyphStyle.accent.opacity(0.10))
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 4) {
                Text(hasTranscript ? "Ready to generate" : "No summary yet")
                    .font(GlyphTypography.sectionHeader)
                Text(hasTranscript ? "Choose a template and generate notes for this recording." : "Record or import audio, then Glyph will transcribe and summarize it.")
                    .font(GlyphTypography.liveCaption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 4)
    }
}

struct AISummaryFallbackText: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 15))
            .lineSpacing(5)
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct AskGlyphPanel: View {
    @EnvironmentObject private var store: MeetingStore
    let session: MeetingSession
    @State private var question = ""
    @State private var scope: MeetingChatScope = .current

    private var currentSession: MeetingSession {
        store.sessions.first(where: { $0.id == session.id }) ?? session
    }

    private var isAsking: Bool {
        store.askingSessionID == session.id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Text("𐦂")
                        .font(.system(size: 25))
                        .foregroundStyle(GlyphStyle.accent)

                    Text("Ask Glyph")
                        .font(.system(size: 22, weight: .bold, design: .default))

                    Spacer()
                }

                AskGlyphScopeControl(scope: $scope, isDisabled: isAsking)
            }
            .padding(.horizontal, 28)
            .padding(.top, 32)
            .padding(.bottom, 18)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
                    if currentSession.chatMessages.isEmpty {
                        AskGlyphEmptyState()
                            .padding(.top, 24)
                    } else {
                        ForEach(currentSession.chatMessages) { message in
                            AskGlyphMessageBubble(message: message)
                        }
                    }

                    if isAsking {
                        AskGlyphThinkingBubble()
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            AskGlyphComposer(
                question: $question,
                scope: scope,
                isAsking: isAsking,
                onSend: send
            )
            .padding(.horizontal, 18)
            .padding(.bottom, 18)
        }
        .background(
            LinearGradient(
                colors: [
                    Color(nsColor: .windowBackgroundColor),
                    Color(nsColor: .controlBackgroundColor).opacity(0.55)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private func send() {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isAsking else { return }
        question = ""
        store.askQuestion(sessionID: session.id, question: trimmed, scope: scope)
    }
}

struct AskGlyphComposer: View {
    @Binding var question: String
    let scope: MeetingChatScope
    let isAsking: Bool
    let onSend: () -> Void

    private var canSend: Bool {
        !isAsking && !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                TextField(scope == .current ? "Ask about this recording..." : "Ask anything across recordings...", text: $question)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .padding(.leading, 14)
                    .frame(height: 48)
                    .onSubmit(onSend)
                    .disabled(isAsking)

                Spacer(minLength: 0)

                Button {
                    onSend()
                } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(canSend ? GlyphStyle.accent : Color.secondary.opacity(0.22))
                            .frame(width: 36, height: 36)

                        if isAsking {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(GlyphPressButtonStyle(scale: 0.94))
                .disabled(!canSend)
                .padding(.trailing, 6)
                .glyphHoverEffect(scale: canSend ? 1.04 : 1)
            }

            HStack(spacing: 8) {
                Text("Local MLX")
                    .font(GlyphTypography.metadata)
                    .foregroundStyle(.secondary)

                Circle()
                    .fill(Color.secondary.opacity(0.6))
                    .frame(width: 3, height: 3)

                Text(scope.title)
                    .font(GlyphTypography.metadata)
                    .foregroundStyle(.secondary)

                Spacer()

                Image(systemName: "paperclip")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 12)
        }
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.50))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(canSend ? GlyphStyle.accent.opacity(0.75) : Color.secondary.opacity(0.18), lineWidth: canSend ? 1.2 : 1)
        }
        .shadow(color: Color.black.opacity(0.10), radius: 18, x: 0, y: 8)
    }
}

struct AskGlyphScopeControl: View {
    @Binding var scope: MeetingChatScope
    let isDisabled: Bool

    var body: some View {
        HStack(spacing: 6) {
            ForEach(MeetingChatScope.allCases, id: \.self) { option in
                Button {
                    scope = option
                } label: {
                    Text(option.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(scope == option ? Color.white : Color.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .contentShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
                        .background {
                            if scope == option {
                                RoundedRectangle(cornerRadius: 17, style: .continuous)
                                    .fill(GlyphStyle.accent)
                            }
                        }
                }
                .buttonStyle(GlyphPressButtonStyle(scale: 0.96, pressedOpacity: 0.88))
                .contentShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
                .glyphHoverEffect(scale: 1.018)
                .disabled(isDisabled)
            }
        }
        .padding(3)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.44))
        .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
    }
}

struct AskGlyphEmptyState: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 14, weight: .medium))
                Text("Ready to explore your recordings")
                    .font(.system(size: 14, weight: .semibold))
            }
            .foregroundStyle(.secondary)

            Text("Ask about summaries, transcripts, decisions, risks, or follow-ups.")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .lineSpacing(4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct AskGlyphMessageBubble: View {
    let message: MeetingChatMessage
    @State private var feedback: Feedback?

    private enum Feedback {
        case positive
        case negative
    }

    private var isUser: Bool {
        message.role == .user
    }

    var body: some View {
        Group {
            if isUser {
                HStack {
                    Spacer(minLength: 54)

                    VStack(alignment: .leading, spacing: 10) {
                        Text(message.text)
                            .font(.system(size: 14))
                            .lineSpacing(4)
                            .textSelection(.enabled)

                        Text("\(message.scope.title)  ·  \(message.createdAt.formatted(date: .omitted, time: .shortened))")
                            .font(GlyphTypography.metadata)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(Color(nsColor: .controlBackgroundColor).opacity(0.44))
                    .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top, spacing: 10) {
                        Text("𐦂")
                            .font(.system(size: 24))
                            .foregroundStyle(GlyphStyle.accent)

                        VStack(alignment: .leading, spacing: 12) {
                            Text(message.text)
                                .font(.system(size: 15))
                                .lineSpacing(6)
                                .textSelection(.enabled)

                            HStack(spacing: 6) {
                                Image(systemName: "doc.text")
                                    .font(.system(size: 13, weight: .medium))

                                Text("Sources: \(message.scope == .current ? "This recording" : "All recordings")")
                                    .font(.system(size: 13))

                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(.green)
                            }
                            .foregroundStyle(.secondary)

                            HStack(spacing: 16) {
                                Button {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(message.text, forType: .string)
                                } label: {
                                    Image(systemName: "doc.on.doc")
                                }
                                .help("Copy answer")
                                .buttonStyle(GlyphPressButtonStyle(scale: 0.88))
                                .glyphHoverEffect(scale: 1.12)

                                Button {
                                    feedback = feedback == .positive ? nil : .positive
                                } label: {
                                    Image(systemName: feedback == .positive ? "hand.thumbsup.fill" : "hand.thumbsup")
                                }
                                .help("Good answer")
                                .buttonStyle(GlyphPressButtonStyle(scale: 0.88))
                                .glyphHoverEffect(scale: 1.12)

                                Button {
                                    feedback = feedback == .negative ? nil : .negative
                                } label: {
                                    Image(systemName: feedback == .negative ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                                }
                                .help("Bad answer")
                                .buttonStyle(GlyphPressButtonStyle(scale: 0.88))
                                .glyphHoverEffect(scale: 1.12)
                            }
                            .font(.system(size: 15))
                            .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

struct AskGlyphThinkingBubble: View {
    @State private var pulse = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 14, weight: .medium))

                Text("Exploring your recordings")
                    .font(.system(size: 14, weight: .medium))
            }
            .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Text("𐦂")
                    .font(.system(size: 24))
                    .foregroundStyle(GlyphStyle.accent)

                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .fill(GlyphStyle.accent.opacity(pulse ? 0.78 : 0.24))
                        .frame(width: 6, height: 6)
                        .animation(
                            .easeInOut(duration: 0.55)
                                .repeatForever(autoreverses: true)
                                .delay(Double(index) * 0.12),
                            value: pulse
                        )
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { pulse = true }
    }
}

struct GeneratingSummaryPlaceholder: View {
    @State private var pulse = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(0..<4, id: \.self) { index in
                HStack(spacing: 16) {
                    Circle()
                        .fill(GlyphStyle.accent.opacity(pulse ? 0.26 : 0.12))
                        .frame(width: 18, height: 18)

                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.secondary.opacity(pulse ? 0.18 : 0.08))
                        .frame(width: [360, 470, 310, 420][index], height: 14)
                }
            }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 0.75).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }
}

struct CollapsibleDocumentSection<Content: View>: View {
    let title: String
    @Binding var isExpanded: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 18) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 16)

                    Text(title)
                        .font(GlyphTypography.sectionHeader)
                        .foregroundStyle(.primary)

                    Spacer()

                    Text(isExpanded ? "Hide" : "Show")
                        .font(GlyphTypography.sectionHeader)
                        .foregroundStyle(GlyphStyle.accentDark)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(GlyphPressButtonStyle(scale: 0.992, pressedOpacity: 0.86))
            .glyphHoverEffect(scale: 1.004)

            if isExpanded {
                content()
            }
        }
    }
}

struct GenerationControls: View {
    @EnvironmentObject private var store: MeetingStore
    let session: MeetingSession
    @State private var isShowingTemplates = false

    private var selectedPrompt: PromptTemplate {
        store.selectedTemplate
    }

    private var isGenerating: Bool {
        store.summarizingSessionID == session.id
    }

    var body: some View {
        HStack(spacing: 12) {
            Menu {
                ForEach(store.templates) { prompt in
                    Button {
                        store.selectPrompt(prompt)
                    } label: {
                        if prompt.id == selectedPrompt.id {
                            Label("\(prompt.icon) \(prompt.name)", systemImage: "checkmark")
                        } else {
                            Text("\(prompt.icon) \(prompt.name)")
                        }
                    }
                }
                Divider()
                Button {
                    isShowingTemplates = true
                } label: {
                    Label("Manage templates", systemImage: "square.and.pencil")
                }
            } label: {
                HStack(spacing: 8) {
                    Text(selectedPrompt.icon)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(selectedPrompt.name)
                            .font(.system(size: 13, weight: .semibold))
                        Text(selectedPrompt.subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Image(systemName: "chevron.down")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .frame(height: 48)
            }
            .buttonStyle(.bordered)
            .disabled(isGenerating || store.isBusy)
            .sheet(isPresented: $isShowingTemplates) {
                NoteTemplatesView()
                    .environmentObject(store)
                    .frame(width: 980, height: 680)
            }

            Button {
                store.generateSession(id: session.id, using: selectedPrompt)
            } label: {
                HStack(spacing: 8) {
                    if isGenerating {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "sparkles")
                    }
                    Text(isGenerating ? "Generating" : generationButtonTitle)
                }
                    .frame(height: 34)
            }
            .buttonStyle(.borderedProminent)
            .disabled(isGenerating || store.isBusy || session.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            if let promptID = session.lastPromptID {
                Text("Last generated with \(store.template(id: promptID).name)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
    }

    private var generationButtonTitle: String {
        session.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Generate" : "Regenerate"
    }
}

struct NoteTemplatesView: View {
    @EnvironmentObject private var store: MeetingStore
    @Environment(\.dismiss) private var dismiss
    @State private var selectedTemplateID: PromptTemplate.ID?
    @State private var draftTemplate: PromptTemplate?

    private var selectedTemplate: PromptTemplate {
        if let draftTemplate { return draftTemplate }
        if let selectedTemplateID {
            return store.template(id: selectedTemplateID)
        }
        return store.selectedTemplate
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            HStack(spacing: 0) {
                templateSidebar
                    .frame(width: 250)

                Divider()

                templateEditor
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            VStack {
                Spacer()

                HStack {
                    if !selectedTemplate.isBuiltIn {
                        Button(role: .destructive) {
                            if let selectedTemplateID {
                                store.deleteTemplate(id: selectedTemplateID)
                                selectTemplate(store.selectedTemplate)
                            }
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        .disabled(selectedTemplateID == nil)
                    }

                    Spacer()

                    Button("Apply template") {
                        if let draftTemplate, !draftTemplate.isBuiltIn {
                            store.updateTemplate(normalizedTemplate(draftTemplate))
                        }
                        store.selectPrompt(selectedTemplate)
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .glyphHoverEffect(scale: 1.018)
                }
                .padding(.horizontal, 20)
                .frame(height: 52)
                .background(.regularMaterial)
            }

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .background(Color(nsColor: .controlBackgroundColor).opacity(0.92))
                    .clipShape(Circle())
            }
            .buttonStyle(GlyphPressButtonStyle(scale: 0.90))
            .glyphHoverEffect(scale: 1.08)
            .padding(16)
        }
        .onAppear {
            selectTemplate(store.selectedTemplate)
        }
    }

    private var templateSidebar: some View {
        VStack(alignment: .leading, spacing: 16) {
            Button {
                let template = store.createTemplate()
                selectTemplate(template)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "plus")
                        .frame(width: 30, height: 30)
                        .background(Color.secondary.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    Text("New template")
                        .font(.system(size: 13, weight: .semibold))
                }
            }
            .buttonStyle(GlyphPressButtonStyle(scale: 0.97))
            .glyphHoverEffect(scale: 1.018)

            Text("My templates")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)

            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(store.settings.customTemplates) { template in
                        Button {
                            selectTemplate(template)
                        } label: {
                            TemplateSidebarRow(
                                template: template,
                                isSelected: selectedTemplateID == template.id
                            )
                        }
                        .buttonStyle(GlyphPressButtonStyle(scale: 0.985, pressedOpacity: 0.90))
                        .glyphHoverEffect(scale: 1.006)
                    }

                    if !store.settings.customTemplates.isEmpty {
                        Divider()
                            .padding(.vertical, 10)
                    }

                    Text("Built in")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)

                    ForEach(PromptTemplate.templates) { template in
                        Button {
                            selectTemplate(template)
                        } label: {
                            TemplateSidebarRow(
                                template: template,
                                isSelected: selectedTemplateID == template.id
                            )
                        }
                        .buttonStyle(GlyphPressButtonStyle(scale: 0.985, pressedOpacity: 0.90))
                        .glyphHoverEffect(scale: 1.006)
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(20)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
    }

    private var templateEditor: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(alignment: .center, spacing: 16) {
                editableTextField(
                    "Emoji",
                    text: Binding(
                        get: { draftTemplate?.icon ?? selectedTemplate.icon },
                        set: { newValue in
                            updateDraft { template in
                                template.icon = template.iconReplacing(with: newValue)
                            }
                        }
                    ),
                    width: 46
                )
                .font(.system(size: 24))

                VStack(alignment: .leading, spacing: 8) {
                    editableTextField(
                        "Template name",
                        text: Binding(
                            get: { draftTemplate?.name ?? selectedTemplate.name },
                            set: { newValue in
                                updateDraft { template in
                                    template.name = newValue
                                }
                            }
                        )
                    )
                    .font(.system(size: 28, weight: .semibold))

                    Text(selectedTemplate.isBuiltIn ? "Built-in template" : "Private to me")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                Spacer()
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Meeting Context")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                editableTextField(
                    "Give Glyph an overview of the meeting and your goals for it",
                    text: Binding(
                        get: { draftTemplate?.meetingContext ?? selectedTemplate.meetingContext },
                        set: { newValue in
                            updateDraft { template in
                                template.meetingContext = newValue
                            }
                        }
                    )
                )
                .padding(12)
                .background(Color(nsColor: .textBackgroundColor).opacity(0.66))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.secondary.opacity(0.18))
                )
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Sections")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)

                ForEach(Array(selectedTemplate.sections.enumerated()), id: \.element.id) { index, section in
                    TemplateSectionEditor(
                        section: section,
                        isEditable: !selectedTemplate.isBuiltIn,
                        onChange: { updated in
                            updateDraft { template in
                                guard template.sections.indices.contains(index) else { return }
                                template.sections[index] = updated
                            }
                        },
                        onDelete: {
                            updateDraft { template in
                                guard template.sections.indices.contains(index), template.sections.count > 1 else { return }
                                template.sections.remove(at: index)
                            }
                        }
                    )
                }

                if !selectedTemplate.isBuiltIn {
                    Button {
                        updateDraft {
                            $0.sections.append(
                                PromptSection(
                                    title: "Section title",
                                    instructions: "Instructions for Glyph..."
                                )
                            )
                        }
                    } label: {
                        Label("Add Section", systemImage: "plus")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
                }
            }

            Spacer()
        }
        .padding(32)
        .disabled(selectedTemplate.isBuiltIn)
        .opacity(selectedTemplate.isBuiltIn ? 0.82 : 1)
    }

    private func selectTemplate(_ template: PromptTemplate) {
        selectedTemplateID = template.id
        draftTemplate = template.isBuiltIn ? nil : template
    }

    private func updateDraft(_ transform: (inout PromptTemplate) -> Void) {
        guard var template = draftTemplate, !template.isBuiltIn else { return }
        transform(&template)
        draftTemplate = template
        store.updateTemplate(normalizedTemplate(template))
    }

    private func normalizedTemplate(_ template: PromptTemplate) -> PromptTemplate {
        var template = template
        let name = template.name.trimmingCharacters(in: .whitespacesAndNewlines)
        template.name = name.isEmpty ? "Untitled template" : name
        let icon = template.icon.trimmingCharacters(in: .whitespacesAndNewlines)
        template.icon = String(icon.first ?? "📝")
        template.sections = template.sections.map {
            PromptSection(
                id: $0.id,
                title: $0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Section title" : $0.title,
                instructions: $0.instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Instructions for Glyph..." : $0.instructions
            )
        }
        if template.sections.isEmpty {
            template.sections = [PromptSection(title: "Summary", instructions: "Summarize the important points.")]
        }
        return template
    }

    private func editableTextField(_ title: String, text: Binding<String>, width: CGFloat? = nil) -> some View {
        TextField(title, text: text)
            .textFieldStyle(.plain)
            .frame(width: width)
    }
}

private extension PromptTemplate {
    func iconReplacing(with newValue: String) -> String {
        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.first ?? "📝")
    }
}

struct TemplateSidebarRow: View {
    let template: PromptTemplate
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            Text(template.icon)
                .font(.system(size: 17))
                .frame(width: 36, height: 36)
                .background(GlyphStyle.accent.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(template.name)
                    .font(.system(size: 14, weight: .medium))
                    .lineLimit(1)
                Text(template.isBuiltIn ? "Glyph" : "Mine")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(isSelected ? Color.secondary.opacity(0.13) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
    }
}

struct TemplateSectionEditor: View {
    let section: PromptSection
    let isEditable: Bool
    let onChange: (PromptSection) -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "circle.grid.2x3.fill")
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
                .padding(.top, 12)

            VStack(alignment: .leading, spacing: 6) {
                TextField("Section title", text: Binding(
                    get: { section.title },
                    set: {
                        var updated = section
                        updated.title = $0
                        onChange(updated)
                    }
                ))
                .font(.system(size: 16, weight: .semibold))
                .textFieldStyle(.plain)
                .disabled(!isEditable)

                TextField("Instructions for Glyph...", text: Binding(
                    get: { section.instructions },
                    set: {
                        var updated = section
                        updated.instructions = $0
                        onChange(updated)
                    }
                ), axis: .vertical)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .textFieldStyle(.plain)
                .lineLimit(1...3)
                .disabled(!isEditable)
            }

            if isEditable {
                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .padding(.top, 8)
            }
        }
        .padding(14)
        .background(Color(nsColor: .textBackgroundColor).opacity(0.66))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.secondary.opacity(0.18))
        )
    }
}

struct GeneratedSummaryView: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Generated Summary")
                .font(GlyphTypography.sectionHeader)

            Text(text)
                .font(GlyphTypography.liveCaption)
                .lineSpacing(6)
                .foregroundStyle(text == "No generated summary yet." ? .secondary : .primary)
        }
    }
}

struct UserNotesDocumentView: View {
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Your Notes")
                .font(GlyphTypography.sectionHeader)

            ZStack(alignment: .topLeading) {
                PlainNotesTextView(text: $text, fontSize: 15, lineSpacing: 0)
                    .padding(16)
                    .frame(minHeight: 120)

                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("Notes you type during the call will appear here.")
                        .font(GlyphTypography.liveCaption)
                        .foregroundStyle(.secondary)
                        .padding(16)
                        .allowsHitTesting(false)
                }
            }
            .background(Color(nsColor: .textBackgroundColor).opacity(0.55))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color.black.opacity(0.06))
            )
        }
    }
}

struct KeyTakeawaysView: View {
    let items: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Key Takeaways")
                .font(GlyphTypography.sectionHeader)

            VStack(alignment: .leading, spacing: 18) {
                ForEach(items.prefix(5), id: \.self) { item in
                    HStack(alignment: .top, spacing: 13) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color.blue)
                            .font(.system(size: 18))
                            .padding(.top, 1)

                        Text(item)
                            .font(GlyphTypography.liveCaption)
                            .lineSpacing(3)
                    }
                }
            }
        }
    }
}

struct TranscriptDocumentView: View {
    let lines: [TranscriptLine]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("Transcript")
                    .font(GlyphTypography.sectionHeader)
                Spacer()
                Button("Show more") {}
                    .buttonStyle(GlyphPressButtonStyle(scale: 0.94))
                    .foregroundStyle(Color.blue)
                    .disabled(lines.count <= 3)
                    .glyphHoverEffect(scale: lines.count <= 3 ? 1 : 1.04)
            }

            VStack(alignment: .leading, spacing: 20) {
                ForEach(lines.prefix(4)) { line in
                    HStack(alignment: .top, spacing: 24) {
                        Text(line.timestamp)
                            .font(GlyphTypography.metadata)
                            .foregroundStyle(.secondary)
                            .frame(width: 48, alignment: .leading)

                        VStack(alignment: .leading, spacing: 5) {
                            Text(line.speaker)
                                .font(GlyphTypography.sidebarRowTitle)
                                .foregroundStyle(.secondary)
                            Text(line.text)
                                .font(GlyphTypography.liveCaption)
                                .lineSpacing(3)
                        }
                    }
                }
            }
        }
    }
}

struct AudioPlayerBar: View {
    @EnvironmentObject private var playback: AudioPlaybackController
    let session: MeetingSession
    @State private var isScrubbing = false
    @State private var scrubTime: Double = 0

    var body: some View {
        HStack(spacing: 18) {
            Button {
                playback.togglePlayPause()
            } label: {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 18))
                    .frame(width: 44, height: 44)
                    .background(Color(nsColor: .controlBackgroundColor))
                    .clipShape(Circle())
            }
            .buttonStyle(GlyphPressButtonStyle(scale: 0.92))
            .disabled(!playback.hasAudio)
            .glyphHoverEffect(scale: playback.hasAudio ? 1.05 : 1)

            Button {
                playback.rewind15()
            } label: {
                Image(systemName: "gobackward.15")
                    .font(.system(size: 21))
            }
            .buttonStyle(GlyphPressButtonStyle(scale: 0.88))
            .disabled(!playback.hasAudio)
            .glyphHoverEffect(scale: playback.hasAudio ? 1.08 : 1)

            Text(formatTime(playback.currentTime))
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 44, alignment: .trailing)

            Slider(
                value: Binding(
                    get: { isScrubbing ? scrubTime : playback.currentTime },
                    set: { scrubTime = $0 }
                ),
                in: 0...max(playback.duration, 0.01),
                onEditingChanged: { editing in
                    if editing {
                        scrubTime = playback.currentTime
                        isScrubbing = true
                    } else {
                        let target = scrubTime
                        isScrubbing = false
                        playback.seek(to: target)
                    }
                }
            )
            .tint(GlyphStyle.accent)
            .disabled(!playback.hasAudio || playback.duration <= 0)

            Text(formatTime(playback.duration))
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 44, alignment: .leading)

            Menu {
                ForEach([0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { rate in
                    Button {
                        playback.setRate(Float(rate))
                    } label: {
                        if abs(Double(playback.playbackRate) - rate) < 0.01 {
                            Label(rateLabel(rate), systemImage: "checkmark")
                        } else {
                            Text(rateLabel(rate))
                        }
                    }
                }
            } label: {
                Text(rateLabel(Double(playback.playbackRate)))
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 38)
            }
            .menuStyle(.borderlessButton)
            .disabled(!playback.hasAudio)
            .glyphHoverEffect(scale: playback.hasAudio ? 1.04 : 1)

            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 18))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 22)
        .frame(height: 72)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Color.black.opacity(0.08))
        )
        .shadow(color: .black.opacity(0.05), radius: 16, y: 8)
        .onAppear {
            playback.load(path: session.audioPath)
            scrubTime = playback.currentTime
        }
        .onChange(of: session.audioPath) { newValue in
            playback.load(path: newValue)
            scrubTime = 0
            isScrubbing = false
        }
        .onChange(of: session.id) { _ in
            playback.load(path: session.audioPath)
            scrubTime = 0
            isScrubbing = false
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "00:00" }
        let rounded = Int(seconds.rounded())
        return String(format: "%02d:%02d", rounded / 60, rounded % 60)
    }

    private func rateLabel(_ rate: Double) -> String {
        if rate == floor(rate) {
            return "\(Int(rate))×"
        }
        return String(format: "%.2g×", rate)
    }
}

struct RecordingCallView: View {
    @EnvironmentObject private var store: MeetingStore
    @State private var isShowingLiveCaptions = false

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                HStack(spacing: 14) {
                    Image(systemName: "record.circle.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(GlyphStyle.accent)

                    VStack(alignment: .leading, spacing: 4) {
                        TextField(
                            "Recording title",
                            text: Binding(
                                get: { store.selectedSession?.title ?? "" },
                                set: { store.setTitle($0) }
                            )
                        )
                        .font(GlyphTypography.meetingTitle)
                        .textFieldStyle(.plain)
                        Text("Microphone and Mac audio")
                            .font(GlyphTypography.metadata)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    RecordingLanguagePicker()

                    Button(role: .destructive) {
                        store.stopRecordingAndTranscribe()
                    } label: {
                        Label("Stop", systemImage: "stop.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .glyphHoverEffect(scale: 1.018)
                }
                .padding(.horizontal, 30)
                .padding(.top, 58)
                .padding(.bottom, 24)

                Divider()

                LiveCallNotesEditor(
                    text: Binding(
                        get: { store.selectedSession?.userNotes ?? "" },
                        set: { store.setUserNotes($0) }
                    )
                )
                .frame(maxWidth: 820, maxHeight: .infinity)
                .padding(.horizontal, 64)
                .padding(.top, 44)
                .padding(.bottom, 92)

                Spacer(minLength: 0)

                StatusBarView()
            }
            .background(Color(nsColor: .windowBackgroundColor))

            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    isShowingLiveCaptions.toggle()
                }
            } label: {
                RecordingActivityIndicator(level: store.audioActivityLevel)
                    .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(GlyphPressButtonStyle(scale: 0.96, pressedOpacity: 0.88))
            .glyphHoverEffect(scale: 1.025)
            .padding(.bottom, 18)
            .popover(isPresented: $isShowingLiveCaptions, arrowEdge: .bottom) {
                LiveCaptionsPopover()
                    .environmentObject(store)
                    .frame(width: 520, height: 420)
            }
            .help("Show live captions")
        }
    }
}

struct LiveCaptionsPopover: View {
    @EnvironmentObject private var store: MeetingStore

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Text("Live Captions")
                    .font(GlyphTypography.sectionHeader)

                Spacer()

                RecordingActivityIndicator(level: store.audioActivityLevel)
            }

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if store.liveCaptionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Listening...")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.primary)
                                Text("Captions will appear here when speech is detected.")
                                    .font(GlyphTypography.liveCaption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.top, 4)
                            .id("caption-bottom")
                        } else {
                            ForEach(store.liveCaptionLines) { line in
                                LiveCaptionRow(line: line)
                            }
                            Color.clear
                                .frame(height: 1)
                                .id("caption-bottom")
                        }
                    }
                    .padding(.vertical, 4)
                }
                .onChange(of: store.liveCaptionText) { _ in
                    proxy.scrollTo("caption-bottom", anchor: .bottom)
                }
            }
        }
        .padding(20)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

struct RecordingLanguagePicker: View {
    @EnvironmentObject private var store: MeetingStore

    private var languageBinding: Binding<String> {
        Binding(
            get: { TranscriptionLanguageOption.normalized(store.settings.language) },
            set: { newValue in
                store.settings.language = TranscriptionLanguageOption.normalized(newValue)
                store.persistSettings()
            }
        )
    }

    var body: some View {
        Menu {
            ForEach(TranscriptionLanguageOption.options) { option in
                Button {
                    languageBinding.wrappedValue = option.id
                } label: {
                    if languageBinding.wrappedValue == option.id {
                        Label(option.name, systemImage: "checkmark")
                    } else {
                        Text(option.name)
                    }
                }
            }
        } label: {
            Label(
                TranscriptionLanguageOption.label(for: store.settings.language),
                systemImage: "globe"
            )
            .labelStyle(.titleAndIcon)
        }
        .menuStyle(.borderlessButton)
        .buttonStyle(.bordered)
        .controlSize(.large)
        .help("Whisper language. Use Auto for multilingual calls.")
        .glyphHoverEffect(scale: 1.018)
    }
}

struct RecordingActivityIndicator: View {
    let level: Double

    private let barCount = 18

    var body: some View {
        TimelineView(.animation) { context in
            let phase = context.date.timeIntervalSinceReferenceDate * 7.5
            HStack(spacing: 8) {
                HStack(alignment: .center, spacing: 3) {
                    ForEach(0..<barCount, id: \.self) { index in
                        Capsule(style: .continuous)
                            .fill(GlyphStyle.accent)
                            .frame(width: 3, height: barHeight(index: index, phase: phase))
                            .opacity(barOpacity(index: index, phase: phase))
                    }
                }
                .frame(width: 105, height: 22)

                Text(level > 0.08 ? "Audio" : "Recording")
                    .font(GlyphTypography.metadata)
                    .foregroundStyle(.secondary)
                    .frame(width: 54, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.72))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(GlyphStyle.accent.opacity(level > 0.08 ? 0.34 : 0.14))
            }
        }
        .frame(height: 34)
        .help("Live audio capture activity")
    }

    private func barHeight(index: Int, phase: Double) -> CGFloat {
        let normalized = min(max(level, 0), 1)
        let idleMotion = 0.12 + 0.08 * sin(phase + Double(index) * 0.6)
        let audioMotion = normalized * (0.38 + 0.62 * abs(sin(phase + Double(index) * 0.9)))
        let strength = max(idleMotion, audioMotion)
        return 4 + CGFloat(strength) * 18
    }

    private func barOpacity(index: Int, phase: Double) -> Double {
        let normalized = min(max(level, 0), 1)
        return min(0.38 + normalized * 0.62 + 0.08 * abs(sin(phase + Double(index))), 1)
    }
}

struct LiveCaptionRow: View {
    let line: LiveCaptionLine

    var body: some View {
        HStack {
            if line.isUser {
                Spacer(minLength: 72)
            }

            Text(line.text)
                .font(GlyphTypography.liveCaption)
                .lineSpacing(3)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(line.isUser ? userBubbleColor : computerBubbleColor)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .frame(maxWidth: 520, alignment: line.isUser ? .trailing : .leading)

            if !line.isUser {
                Spacer(minLength: 72)
            }
        }
        .frame(maxWidth: .infinity, alignment: line.isUser ? .trailing : .leading)
    }

    private var userBubbleColor: Color {
        Color(nsColor: .controlAccentColor).opacity(0.22)
    }

    private var computerBubbleColor: Color {
        Color(nsColor: .controlBackgroundColor)
    }
}

struct LiveCallNotesEditor: View {
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Your Notes")
                    .font(GlyphTypography.sectionHeader)
                Spacer()
                Image(systemName: "square.and.pencil")
                    .foregroundStyle(.secondary)
            }

            ZStack(alignment: .topLeading) {
                PlainNotesTextView(text: $text, fontSize: 17, lineSpacing: 5)
                    .padding(18)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("Type rough notes here during the call. The local LLM will combine these notes with the transcript after the call.")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                        .lineSpacing(4)
                        .padding(18)
                        .allowsHitTesting(false)
                }
            }
            .background(Color(nsColor: .textBackgroundColor).opacity(0.68))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.black.opacity(0.07))
            )
        }
        .frame(maxHeight: .infinity)
    }
}

struct StatusBarView: View {
    @EnvironmentObject private var store: MeetingStore

    var body: some View {
        HStack(spacing: 10) {
            switch store.status {
            case .recording:
                Image(systemName: "record.circle.fill").foregroundStyle(.red)
            case .transcribing, .summarizing:
                ProgressView().controlSize(.small)
            case .failed:
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            case .idle:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }

            Text(store.status.label)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer()
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

struct EmptyDocumentView: View {
    @EnvironmentObject private var store: MeetingStore

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "waveform.and.mic")
                .font(.system(size: 42))
                .foregroundStyle(.secondary)
            Text("No recording selected")
                .font(.title2)
            Button {
                store.startRecording()
            } label: {
                Label("New recording", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct TranscriptLine: Identifiable {
    let id = UUID()
    let timestamp: String
    let speaker: String
    let text: String

    static func makeLines(from transcript: String) -> [TranscriptLine] {
        let rawLines = transcript
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let lines = rawLines.enumerated().map { index, line in
            TranscriptLine(
                timestamp: timestamp(for: index),
                speaker: "Speaker",
                text: line
            )
        }

        if lines.isEmpty {
            return [
                TranscriptLine(timestamp: "00:00", speaker: "Transcript", text: "No transcript yet.")
            ]
        }

        return lines
    }

    private static func timestamp(for index: Int) -> String {
        let seconds = index * 15
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}

enum MarkdownSections {
    static func summary(from notes: String) -> String? {
        let bullets = bullets(afterHeading: "Summary", in: notes)
        if !bullets.isEmpty {
            return bullets.joined(separator: "\n")
        }

        return firstParagraph(in: notes)
    }

    static func bullets(afterHeading heading: String, in markdown: String) -> [String] {
        let lines = markdown
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }

        guard let headingIndex = lines.firstIndex(where: { normalizedHeading($0) == heading.lowercased() }) else {
            return []
        }

        var items: [String] = []
        for line in lines.dropFirst(headingIndex + 1) {
            if line.hasPrefix("#") { break }
            if line.hasPrefix("- ") {
                let item = String(line.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !item.isEmpty && item.lowercased() != "none captured." {
                    items.append(item)
                }
            }
        }
        return items
    }

    private static func firstParagraph(in markdown: String) -> String? {
        let cleaned = markdown
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
            .prefix(2)
            .joined(separator: "\n")

        return cleaned.isEmpty ? nil : cleaned
    }

    private static func normalizedHeading(_ line: String) -> String {
        line
            .trimmingCharacters(in: CharacterSet(charactersIn: "# "))
            .lowercased()
    }
}

struct SettingsView: View {
    @EnvironmentObject private var store: MeetingStore

    var body: some View {
        Form {
            Section("MLX") {
                TextField("Python executable", text: Binding(
                    get: { store.settings.pythonExecutable },
                    set: {
                        store.settings.pythonExecutable = $0
                        store.persistSettings()
                    }
                ))

                TextField("Live captions Whisper model", text: Binding(
                    get: { store.settings.liveWhisperModel },
                    set: {
                        store.settings.liveWhisperModel = $0.isEmpty ? AppSettings.defaultLiveWhisperModel : $0
                        store.settings.whisperModel = store.settings.liveWhisperModel
                        store.persistSettings()
                    }
                ))

                TextField("Final transcription Whisper model", text: Binding(
                    get: { store.settings.finalWhisperModel },
                    set: {
                        store.settings.finalWhisperModel = $0.isEmpty ? AppSettings.defaultFinalWhisperModel : $0
                        store.persistSettings()
                    }
                ))

                Text("Live captions favor speed. Final transcription can use a larger model for better accuracy.")
                    .font(GlyphTypography.metadata)
                    .foregroundStyle(.secondary)

                TextField("LLM model", text: Binding(
                    get: { store.settings.llmModel },
                    set: {
                        store.settings.llmModel = $0
                        store.persistSettings()
                    }
                ))

                Picker("Language", selection: Binding(
                    get: { TranscriptionLanguageOption.normalized(store.settings.language) },
                    set: {
                        store.settings.language = TranscriptionLanguageOption.normalized($0)
                        store.persistSettings()
                    }
                )) {
                    ForEach(TranscriptionLanguageOption.options) { option in
                        Text("\(option.name) (\(option.detail))")
                            .tag(option.id)
                    }
                }

                Stepper(
                    "Summary token limit: \(store.settings.summaryTokenLimit)",
                    value: Binding(
                        get: { store.settings.summaryTokenLimit },
                        set: {
                            store.settings.summaryTokenLimit = $0
                            store.persistSettings()
                        }
                    ),
                    in: 200...3000,
                    step: 100
                )
            }

            Section("Recording") {
                Toggle("Keep audio recordings", isOn: Binding(
                    get: { store.settings.keepAudioRecordings },
                    set: {
                        store.settings.keepAudioRecordings = $0
                        store.persistSettings()
                    }
                ))

                Text("When off, Glyph uses temporary audio for transcription and deletes it after processing. Transcripts, notes, and summaries are still saved.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(24)
    }
}

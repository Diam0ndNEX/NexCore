import AVFoundation
import Speech
import SwiftUI
import UIKit

// The pieces around a chat (6.2): how it answers, what one can add, the
// first page of a new chat, and speaking instead of typing.

extension ThinkingLevel {
    var about: String {
        switch self {
        case .off: "Answers at once"
        case .low: "A short look first"
        case .high: "For code and plans"
        case .xhigh: "Takes its time, for hard problems"
        }
    }
}

enum ChatText {
    /// The beginning of an answer without the marks of its markup.
    static func excerpt(_ text: String, around needle: String = "") -> String {
        var plain = String(text.prefix(needle.isEmpty ? 400 : 200_000))
        if !needle.isEmpty, let hit = plain.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) {
            let from = plain.index(hit.lowerBound, offsetBy: -40, limitedBy: plain.startIndex) ?? plain.startIndex
            let to = plain.index(hit.upperBound, offsetBy: 120, limitedBy: plain.endIndex) ?? plain.endIndex
            plain = (from > plain.startIndex ? "…" : "") + String(plain[from..<to])
        }
        for mark in ["```", "**", "__", "`", "#", "> ", "| "] { plain = plain.replacingOccurrences(of: mark, with: " ") }
        return plain.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
    /// The same with what was searched in bold.
    static func marked(_ text: String, _ needle: String) -> AttributedString {
        var out = AttributedString(text)
        guard !needle.isEmpty, let hit = out.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) else { return out }
        out[hit].font = .caption.bold()
        out[hit].foregroundColor = .primary
        return out
    }
    /// 11:39 today, Fri this week, 28 Dec before.
    static func time(_ date: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return date.formatted(date: .omitted, time: .shortened) }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        return days < 7 ? date.formatted(.dateTime.weekday(.abbreviated)) : date.formatted(.dateTime.day().month(.abbreviated))
    }
    static func group(_ date: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        return days <= 0 ? "Today" : days == 1 ? "Yesterday" : days < 7 ? "This week" : "Earlier"
    }
}

/// How the model answers, and everything else about this chat.
struct ChatOptionsView: View {
    enum Wish { case files, instructions, context, find, model }
    let conversation: Conversation?
    let wish: (Wish) -> Void
    @EnvironmentObject private var chat: ChatStore
    @EnvironmentObject private var model: ModelStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Spacing.md) {
                    RowGroup(title: "How much it thinks", note: "Counts for all chats from now on.") {
                        ForEach(ThinkingLevel.allCases) { level in
                            Button { chat.thinking = level } label: {
                                HStack {
                                    RowLabel(title: level.label, detail: level.about)
                                    if chat.thinking == level { Image(systemName: "checkmark").font(.subheadline.weight(.semibold)) }
                                }
                                .contentShape(Rectangle())
                            }
                            .accessibilityAddTraits(chat.thinking == level ? .isSelected : [])
                        }
                    }
                    RowGroup {
                        row("cube", "Model", value: model.active?.model?.name ?? "", .model)
                        Menu {
                            Picker("Longest answer", selection: $chat.maxTokens) {
                                Text("No limit").tag(0)
                                ForEach([1024, 2048, 4096, 8192, 16_384], id: \.self) { Text("\($0) tokens").tag($0) }
                            }
                        } label: { RowLabel(icon: "text.alignleft", title: "Longest answer", value: chat.maxTokens == 0 ? "No limit" : "\(chat.maxTokens) tokens", chevron: true) }
                        Toggle(isOn: $chat.makesFiles) { RowLabel(icon: "doc.badge.plus", title: "May make files", detail: "And run scripts, after asking you") }
                    }
                    RowGroup(title: "This chat") {
                        row("text.quote", "Instructions", detail: "Only for this chat", value: conversation?.systemPrompt?.isEmpty == false ? "Set" : "", .instructions)
                        row("folder", "Files in it", .files)
                        if conversation?.messages.isEmpty == false {
                            row("chart.pie", "How full it is", .context)
                            row("magnifyingglass", "Find in it", .find)
                        }
                    }
                    if let conversation, !conversation.messages.isEmpty {
                        HStack(spacing: Spacing.sm) {
                            Button("Save to Files") { give(conversation, HandOver.save) }
                            Button("Share") { give(conversation, HandOver.share) }
                        }
                        .buttonStyle(.nexSecondary)
                    }
                }
                .padding(Spacing.md)
            }
            .nexCanvas()
            .navigationTitle("How it answers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .loads { if model.info == nil { await model.refresh() } }
    }

    private func row(_ icon: String, _ title: String, detail: String = "", value: String = "", _ what: Wish) -> some View {
        Button {
            dismiss()
            wish(what)
        } label: { RowLabel(icon: icon, title: title, detail: detail, value: value, chevron: true) }
    }
    private func give(_ conversation: Conversation, _ how: @escaping @MainActor ([URL]) -> Void) {
        guard let file = try? HandOver.file("\(conversation.title.prefix(60)).md", ChatStore.markdown(conversation)) else { return }
        dismiss()
        how([file])
    }
}

/// What one can put into a question.
struct ChatAddView: View {
    enum Wish { case camera, photos, files, laptop, clipboard, prompts, screen }
    let prompts: Int
    let wish: (Wish) -> Void
    @EnvironmentObject private var connection: ConnectionManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Add").font(NexFont.heading).padding(.top, Spacing.xs)
            HStack(spacing: Spacing.xs) {
                if CameraView.isAvailable { ChoiceButton(icon: "camera", title: "Camera", chosen: false) { take(.camera) } }
                ChoiceButton(icon: "photo", title: "Photos", chosen: false) { take(.photos) }
                ChoiceButton(icon: "doc", title: "File", chosen: false) { take(.files) }
            }
            RowGroup {
                Button { take(.laptop) } label: { RowLabel(icon: "laptopcomputer", title: "From the laptop", detail: "Any file", chevron: true) }
                    .disabled(!connection.linkState.isConnected)
                Button { take(.screen) } label: { RowLabel(icon: "display", title: "The laptop's screen", detail: "A picture of how it is now", chevron: true) }
                    .disabled(!connection.linkState.isConnected)
                if UIPasteboard.general.hasImages {
                    Button { take(.clipboard) } label: { RowLabel(icon: "doc.on.clipboard", title: "The picture you copied", chevron: true) }
                }
                Button { take(.prompts) } label: { RowLabel(icon: "text.book.closed", title: "A saved prompt", value: prompts == 0 ? "" : "\(prompts)", chevron: true) }
            }
            Spacer(minLength: 0)
        }
        .padding(Spacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .nexCanvas()
        .presentationDetents([.height(390), .large])
        .presentationDragIndicator(.visible)
    }
    private func take(_ what: Wish) {
        dismiss()
        wish(what)
    }
}

/// Walks through the laptop's folders to one file.
struct LaptopFilePicker: View {
    let chosen: (DiskItem) -> Void
    @EnvironmentObject private var disk: DiskStore
    @Environment(\.dismiss) private var dismiss
    @State private var path: [String] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: Spacing.md) {
                    if !disk.recent.isEmpty { group("Last used", disk.recent.prefix(5).map { (LaptopPath.name($0), $0) }, "clock") }
                    if !disk.favourites.isEmpty { group("Favourites", disk.favourites.map { (LaptopPath.name($0), $0) }, "star") }
                    if let places = disk.places {
                        group("Folders", places.places.map { ($0.name, $0.path) }, "folder")
                        group("Drives", places.drives.map { ($0.label, $0.path) }, "internaldrive")
                    } else if let problem = disk.problem { Notice(level: "bad", text: problem).nexCard() } else { ProgressView().padding(.top, 60) }
                }
                .padding(Spacing.md)
            }
            .nexCanvas()
            .navigationTitle("From the laptop")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .navigationDestination(for: String.self) { folder in
                LaptopFileLevel(folder: folder) { item in
                    chosen(item)
                    dismiss()
                }
            }
            .loads { if disk.places == nil { await disk.loadPlaces() } }
        }
    }
    private func group(_ title: String, _ all: [(String, String)], _ icon: String) -> some View {
        RowGroup(title: title) {
            ForEach(all, id: \.1) { name, folder in
                NavigationLink(value: folder) { RowLabel(icon: icon, title: name, detail: folder, chevron: true) }
            }
        }
    }
}
private struct LaptopFileLevel: View {
    let folder: String
    let chosen: (DiskItem) -> Void
    @EnvironmentObject private var disk: DiskStore
    @EnvironmentObject private var connection: ConnectionManager
    @State private var items: [DiskItem]?
    @State private var error: String?
    @State private var filter = ""

    var body: some View {
        List {
            if let error { Notice(level: "bad", text: error).listRowBackground(Theme.surface) }
            ForEach((items ?? []).filter { filter.isEmpty || $0.name.localizedStandardContains(filter) }) { item in
                Group {
                    if item.isFolder {
                        NavigationLink(value: item.path) { DiskRow(item: item) }
                    } else {
                        Button { Task { if await disk.allow(item) { chosen(item) } } } label: { DiskRow(item: item) }.buttonStyle(.plain)
                    }
                }
                .listRowBackground(Theme.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .nexCanvas()
        .overlay { if items == nil, error == nil { ProgressView() } }
        .searchable(text: $filter, prompt: "Search this folder")
        .navigationTitle(LaptopPath.name(folder))
        .navigationBarTitleDisplayMode(.inline)
        .loads {
            do {
                let all = try await connection.call { try await $0.diskList(folder) }.entries
                items = DiskSort.sorted(all.filter { disk.showHidden || $0.hidden != true }, by: .name, reversed: false, foldersFirst: true)
                error = nil
            } catch { if !error.isCancelled { self.error = error.localizedDescription } }
        }
    }
}

/// Words as they are spoken, for the text field. Stops by itself when one
/// pauses for long.
@MainActor
final class Dictation: ObservableObject {
    @Published private(set) var listening = false
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var silence: Task<Void, Never>?

    func toggle(_ heard: @escaping (String) -> Void, failed: @escaping (String) -> Void) {
        if listening { return stop() }
        Task {
            guard await Self.allowed() else { return failed("Allow the microphone and speech recognition for NexCore in iOS Settings.") }
            do { try start(heard) } catch {
                stop()
                failed(error.localizedDescription)
            }
        }
    }
    func stop() {
        silence?.cancel()
        guard listening else { return }
        listening = false
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.finish()
        (request, task) = (nil, nil)
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        // Otherwise "Read aloud" would be silent afterwards.
        try? session.setCategory(.soloAmbient)
    }

    private nonisolated static func allowed() async -> Bool {
        let speech = await withCheckedContinuation { done in SFSpeechRecognizer.requestAuthorization { done.resume(returning: $0 == .authorized) } }
        guard speech else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }
    private func start(_ heard: @escaping (String) -> Void) throws {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: Locale.preferredLanguages.first ?? "en-US")) ?? SFSpeechRecognizer(), recognizer.isAvailable else {
            throw BridgeError.server(code: "speech", message: "Speech recognition is not available right now.")
        }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: .duckOthers)
        try session.setActive(true, options: .notifyOthersOnDeactivation)
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        // What one says stays on the phone where that is possible.
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        self.request = request
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { throw BridgeError.server(code: "speech", message: "There is no microphone.") }
        Self.tap(input, format, request)
        engine.prepare()
        try engine.start()
        listening = true
        rest()
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let over = error != nil || result?.isFinal == true
            Task { @MainActor in
                guard let self, self.listening else { return }
                if let text { heard(text) }
                if over { self.stop() } else { self.rest() }
            }
        }
    }
    /// Called on the audio thread, so it must not belong to the main one.
    private nonisolated static func tap(_ input: AVAudioInputNode, _ format: AVAudioFormat, _ request: SFSpeechAudioBufferRecognitionRequest) {
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
    }
    private func rest() {
        silence?.cancel()
        silence = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled { self?.stop() }
        }
    }
}

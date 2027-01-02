import SwiftUI

// "When this happens, do that", on the laptop. It works while the app is
// closed.

struct Automation: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var when: String
    var then: String
    var enabled: Bool
    var service: String?
    var commandId: String?
    var target: String?
    var action: String?
    var message: String?
    var waitMinutes: Int?
    var lastRun: Double?
    var lastOk: Bool?
    var metric: String?
    var above: Bool?
    var value: Double?
    var minutes: Int?
}
/// A number a rule can watch.
struct AutomationNumber: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var unit: String
    var low: Double
    var high: Double
}
struct AutomationWhen: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var needsService: Bool
}
struct AutomationThen: Codable, Hashable, Identifiable {
    var id: String
    var name: String
}
struct AutomationList: Codable, Hashable {
    var automations: [Automation]
    var when: [AutomationWhen]
    var then: [AutomationThen]
    /// Since 5.3.
    var numbers: [AutomationNumber]?
}
struct AutomationReply: Codable, Hashable { var automation: Automation }
struct AutomationRequest: Encodable {
    var name = ""
    var when = ""
    var then = ""
    var service: String?
    var commandId: String?
    var target: String?
    var action: String?
    var message: String?
    var waitMinutes = 5
    var metric: String?
    var above: Bool?
    var value: Double?
    var minutes: Int?
}

struct AutomationsView: View {
    @EnvironmentObject private var connection: ConnectionManager
    @EnvironmentObject private var services: ServiceStore
    @EnvironmentObject private var commands: CommandStore
    @EnvironmentObject private var toaster: Toaster
    @Environment(\.dismiss) private var dismiss
    @State private var list: AutomationList?
    @State private var error: String?
    @State private var adding = false
    @State private var planning = false
    @State private var keeps: [FolderKeep] = []
    @State private var running: String?

    /// What comes next by the clock.
    private var next: String {
        let plans = commands.schedules.filter(\.enabled).compactMap { s in s.nextRun.map { ($0, s.commandName ?? s.commandId) } }
            + keeps.filter { $0.enabled && $0.mode != "manual" }.compactMap { k in k.nextRun.map { ($0, k.name) } }
        guard let first = plans.min(by: { $0.0 < $1.0 }) else { return "On the laptop, also while the app is closed" }
        return "Next: \(first.1), \(ChatText.time(Date(timeIntervalSince1970: first.0)))"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    Text(next).font(.subheadline).foregroundStyle(.secondary)
                    if let error { Notice(level: "bad", text: error).nexCard() }
                    byTheClock
                    ifSomethingHappens
                    oneTap
                }
                .padding(.horizontal, Spacing.md)
                .padding(.bottom, Spacing.xl)
                .frame(maxWidth: 780)
                .frame(maxWidth: .infinity)
            }
            .nexCanvas()
            .navigationTitle("By itself")
            .refreshable { await loadAll() }
            .loads { await loadAll() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("If something happens", systemImage: "bolt") { adding = true }.disabled(list == nil)
                        Button("A command by the clock", systemImage: "clock") { planning = true }.disabled(commands.commands.isEmpty)
                    } label: { Label("New", systemImage: "plus") }
                }
            }
            .sheet(isPresented: $adding) {
                if let list {
                    AutomationEditor(list: list) { await load() }.modifier(SheetLook())
                }
            }
            .sheet(isPresented: $planning, onDismiss: { Task { await commands.refreshSchedules() } }) { ScheduleEditor().modifier(SheetLook()) }
        }
    }

    private var byTheClock: some View {
        RowGroup(title: "By the clock", note: commands.schedules.isEmpty ? "For example a saved command every night at 3." : "") {
            ForEach(commands.schedules) { ScheduleRow(schedule: $0) }
            ForEach(keeps) { keep in
                NavigationLink { KeepsView() } label: {
                    RowLabel(icon: "archivebox", title: keep.name, detail: keep.lastOk == false ? "The last backup failed" : "Folder backup, keeps \(keep.copies)",
                             value: keep.enabled ? keep.nextRun.map { ChatText.time(Date(timeIntervalSince1970: $0)) } ?? "By hand" : "Off", chevron: true)
                }
            }
            NavigationLink { KeepsView() } label: { RowLabel(icon: "plus", title: "Back up folders", chevron: true) }
        }
    }
    private var ifSomethingHappens: some View {
        RowGroup(title: "If something happens", note: list?.automations.isEmpty == true ? "For example: when Basalt crashes, tell me. Or when a long command is done, shut the laptop down." : "") {
            ForEach(list?.automations ?? []) { row($0) }
            if let list {
                Button { adding = true } label: { RowLabel(icon: "plus", title: list.automations.isEmpty ? "Make the first one" : "Another one", chevron: true) }
            } else if error == nil {
                HStack { ProgressView() }.frame(maxWidth: .infinity, minHeight: 44)
            }
        }
    }
    @ViewBuilder
    private var oneTap: some View {
        if !commands.commands.isEmpty {
            RowGroup(title: "One tap") {
                ForEach(commands.commands) { command in
                    HStack {
                        RowLabel(icon: "terminal", title: command.name, detail: String((command.command ?? "").prefix(80)))
                        RunCommandButton(command: command) { running in if running { ProgressView() } else { Text("Run") } }.buttonStyle(.nexRow)
                    }
                }
            }
        }
    }
    private func loadAll() async {
        await load()
        if commands.commands.isEmpty { await commands.refresh() }
        await commands.refreshSchedules()
        if services.services.isEmpty { await services.refresh() }
        if let fresh = try? await connection.call({ try await $0.keeps() }) { keeps = fresh }
    }

    private func row(_ rule: Automation) -> some View {
        HStack {
            Toggle(isOn: Binding(get: { rule.enabled }, set: { on in work { try await $0.setAutomation(rule.id, enabled: on) } })) {
                RowLabel(icon: "bolt", title: rule.name.isEmpty ? "When \(name(when: rule))" : rule.name,
                         detail: sentence(rule) + (rule.lastRun.map { "\n\(rule.lastOk == false ? "Failed" : "Ran") \(Format.ago($0))" } ?? ""))
            }
            Menu {
                Button("Try it now", systemImage: "play") { tryOut(rule) }
                Button("Delete", systemImage: "trash", role: .destructive) { work { try await $0.deleteAutomation(rule.id) } }
            } label: {
                if running == rule.id { ProgressView().frame(width: 32, height: 44) } else { Image(systemName: "ellipsis").foregroundStyle(.secondary).frame(width: 32, height: 44) }
            }
            .accessibilityLabel("Options")
        }
    }
    private func service(_ id: String?) -> String {
        services.services.first { $0.id == id }.map { Format.shortName($0.name) } ?? id ?? "a service"
    }
    private func name(when rule: Automation) -> String {
        if let metric = rule.metric, let value = rule.value {
            let number = list?.numbers?.first { $0.id == metric }
            let time = (rule.minutes ?? 0) > 0 ? " for \(rule.minutes ?? 0) min" : ""
            return "\(number?.name ?? metric) is \(rule.above == true ? "over" : "under") \(value.formatted()) \(number?.unit ?? "")\(time)"
        }
        let text = list?.when.first { $0.id == rule.when }?.name ?? rule.when
        return rule.service == nil ? text : text.replacingOccurrences(of: "a service", with: service(rule.service))
    }
    private func sentence(_ rule: Automation) -> String {
        let action: String = switch rule.then {
        case "command": "run “\(commands.commands.first { $0.id == rule.commandId }?.name ?? rule.commandId ?? "a command")”"
        case "service": "\(rule.action ?? "restart") \(service(rule.target))"
        case "notify": "push: \(rule.message ?? "")"
        default: list?.then.first { $0.id == rule.then }?.name ?? rule.then
        }
        return "When \(name(when: rule)): \(action)"
    }
    private func load() async {
        do {
            list = try await connection.call { try await $0.automations() }
            error = nil
        } catch {
            if !error.isCancelled { self.error = error.localizedDescription }
        }
    }
    private func work(_ action: @escaping (BridgeClient) async throws -> Void) {
        Task {
            guard await BiometricGate.allow("Change automations on the laptop") else { return await load() }
            do { try await connection.call(action) } catch { toaster.show(error) }
            await load()
        }
    }
    private func tryOut(_ rule: Automation) {
        Task {
            guard await BiometricGate.allow("Run this on the laptop") else { return }
            running = rule.id
            defer { running = nil }
            do {
                let result = try await connection.call { try await $0.runAutomation(rule.id) }
                toaster.show(result.message ?? "Done", failed: !result.ok)
            } catch { toaster.show(error) }
            await load()
        }
    }
}

private struct AutomationEditor: View {
    let list: AutomationList
    let done: () async -> Void
    @EnvironmentObject private var connection: ConnectionManager
    @EnvironmentObject private var services: ServiceStore
    @EnvironmentObject private var commands: CommandStore
    @Environment(\.dismiss) private var dismiss
    @State private var rule = AutomationRequest()
    @State private var error: String?
    @State private var saving = false

    private var needsService: Bool { list.when.first { $0.id == rule.when }?.needsService ?? false }
    private var number: AutomationNumber? { list.numbers?.first { $0.id == rule.metric } }

    @ViewBuilder
    private var numberFields: some View {
        Picker("Number", selection: Binding(get: { rule.metric ?? "" }, set: { choose($0) })) {
            ForEach(list.numbers ?? []) { Text($0.name).tag($0.id) }
        }
        Picker("Is", selection: Binding(get: { rule.above ?? true }, set: { rule.above = $0 })) {
            Text("over").tag(true)
            Text("under").tag(false)
        }
        .pickerStyle(.segmented)
        LabeledContent(number?.unit ?? "") {
            TextField("Limit", value: Binding(get: { rule.value ?? 0 }, set: { rule.value = $0 }), format: .number)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
        }
        Stepper((rule.minutes ?? 0) == 0 ? "At once" : "For \(rule.minutes ?? 0) min", value: Binding(get: { rule.minutes ?? 0 }, set: { rule.minutes = $0 }), in: 0...240)
    }

    private func choose(_ metric: String) {
        rule.metric = metric
        let usual: [String: (Bool, Double)] = ["gpu_temp": (true, 85), "gpu_load": (false, 5), "vram": (true, 95), "cpu": (true, 90),
                                               "ram_free": (false, 2), "battery": (false, 30), "disk_free": (false, 20), "download": (true, 10)]
        let start = usual[metric] ?? (true, 50)
        rule.above = start.0
        rule.value = start.1
        rule.minutes = metric == "battery" || metric == "disk_free" ? 0 : 5
    }

    private var usesLimits: Bool { ["gpu_hot", "ram_low", "disk_low"].contains(rule.when) }

    var body: some View {
        NavigationStack {
            Form {
                Section("When") {
                    Picker("This happens", selection: $rule.when) { ForEach(list.when) { Text($0.name).tag($0.id) } }
                    if needsService {
                        Picker("Service", selection: Binding(get: { rule.service ?? "" }, set: { rule.service = $0 })) {
                            ForEach(services.services) { Text(Format.shortName($0.name)).tag($0.id) }
                        }
                    }
                    if rule.when == "number" { numberFields }
                    if usesLimits { Notice(level: "info", text: "Uses the limits in Settings > Watchdog, and the watchdog has to be on.") }
                }
                Section("Then") {
                    Picker("Do this", selection: $rule.then) { ForEach(list.then) { Text($0.name).tag($0.id) } }
                    switch rule.then {
                    case "command":
                        Picker("Command", selection: Binding(get: { rule.commandId ?? "" }, set: { rule.commandId = $0 })) {
                            ForEach(commands.commands) { Text($0.name).tag($0.id) }
                        }
                    case "service":
                        Picker("Service", selection: Binding(get: { rule.target ?? "" }, set: { rule.target = $0 })) {
                            ForEach(services.services.filter { $0.id != "bridge" && $0.statusOnly != true }) { Text(Format.shortName($0.name)).tag($0.id) }
                        }
                        Picker("Action", selection: Binding(get: { rule.action ?? "restart" }, set: { rule.action = $0 })) {
                            Text("Restart").tag("restart")
                            Text("Start").tag("start")
                            Text("Stop").tag("stop")
                        }
                    case "notify":
                        TextField("Message", text: Binding(get: { rule.message ?? "" }, set: { rule.message = $0 }))
                        Notice(level: "info", text: "Pushes need ntfy, see Settings > Alerts.")
                    default: EmptyView()
                    }
                }
                Section {
                    Stepper("Then rest for \(rule.waitMinutes) min", value: $rule.waitMinutes, in: 1...240)
                    TextField("Name (optional)", text: $rule.name)
                } footer: { Text("Works on the laptop, also when the app is closed.") }
                if let error { Notice(level: "bad", text: error) }
            }
            .scrollContentBackground(.hidden)
            .nexCanvas()
            .navigationTitle("New automation")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                guard rule.when.isEmpty else { return }
                rule.when = list.when.first?.id ?? ""
                rule.then = list.then.first { $0.id == "notify" }?.id ?? list.then.first?.id ?? ""
                rule.service = services.services.first?.id
                rule.target = services.services.first { $0.id != "bridge" && $0.statusOnly != true }?.id
                rule.commandId = commands.commands.first?.id
                rule.action = "restart"
            }
            .onChange(of: rule.when) { _, when in
                if when == "number", rule.metric == nil { choose(list.numbers?.first?.id ?? "gpu_temp") }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Add", action: save).disabled(saving) }
            }
        }
    }
    private func save() {
        saving = true
        Task {
            defer { saving = false }
            guard await BiometricGate.allow("Add an automation on the laptop") else { return }
            do {
                try await connection.call { try await $0.addAutomation(rule) }
                Haptics.success()
                await done()
                dismiss()
            } catch {
                if !error.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}

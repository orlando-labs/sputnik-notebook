import SwiftUI

@MainActor
final class NotebookPermissionReviewController: ObservableObject {
    struct Choice: Identifiable {
        let worker: String
        let title: String
        let requested: String
        var grant: String
        var id: String { worker + "\n" + requested }
    }
    @Published var choices: [Choice] = []
    @Published var selected = Set<String>()
    @Published private(set) var busy = false
    @Published private(set) var loaded = false
    @Published private(set) var error: String?
    @Published private(set) var note = ""
    private let model: NotebookModel
    private let document: UUID
    private let execution: String?
    private var baseline: NotebookPermissionRequests?
    private var root: URL? { model.snapshot.map { URL(fileURLWithPath: $0.path) } }
    var current: Bool { model.documentIdentity == document && model.remote.selected == execution }
    var canApply: Bool { current && loaded && !busy && !model.busy && !model.remote.busy && !model.executingWorker && !model.remote.active && !model.dependencyOperationActive }

    init(model: NotebookModel) {
        self.model = model; document = model.documentIdentity; execution = model.remote.selected
    }

    func load() async {
        guard current, !busy, let root else { return }
        busy = true; loaded = false; error = nil; note = ""; choices = []; selected = []
        defer { busy = false }
        do {
            let requests = try NotebookPermissionRequests.read(from: root)
            baseline = requests
            let dependencies = NotebookDependencyController(model: model)
            await dependencies.load()
            guard current, !Task.isCancelled else { return }
            let inventory = dependencies.inventory
            var warnings: [String] = []
            if let issue = dependencies.error { warnings.append("Package permissions could not be checked: " + issue) }
            else if !inventory.uncheckedPackages.isEmpty {
                warnings.append("Restore these packages, then reload permissions: " + inventory.uncheckedPackages.joined(separator: ", ") + ".")
            }
            var targets = requests.workers
            let sheets = model.snapshot?.tabs.filter { $0.kind == "sheet" } ?? []
            for tab in sheets {
                targets[tab.id] = Set((targets[tab.id] ?? []) + inventory.requiredGrants).sorted()
            }
            var result: [Choice] = []
            for key in targets.keys.sorted() {
                let settings: NotebookWorkerSettings
                let title: String
                if key == "@book" {
                    settings = try await model.bookWorkerSettings(); title = "Entire notebook, including future sheets"
                } else if let tab = model.snapshot?.tabs.first(where: { $0.id == key }), execution == nil || tab.kind == "sheet" {
                    settings = try await model.workerSettings(for: tab); title = tab.title
                } else { continue }
                let missing = try missingWorkerGrants(targets[key] ?? [], from: settings.grants)
                result += missing.map { Choice(worker: key, title: title, requested: $0, grant: $0) }
            }
            guard current, !Task.isCancelled else { return }
            choices = result; selected = Set(result.map(\.id)); loaded = true
            note = warnings.joined(separator: "\n")
        } catch { if current { self.error = error.localizedDescription } }
    }

    func apply() async {
        guard canApply, let root, !selected.isEmpty else { return }
        busy = true; error = nil
        model.pauseForDependencyChanges()
        model.dependencyOperationActive = true; model.remote.dependencyOperationActive = true
        defer { busy = false; model.dependencyOperationActive = false; model.remote.dependencyOperationActive = false }
        do {
            let latest = try NotebookPermissionRequests.read(from: root)
            guard latest.workers == baseline?.workers else {
                throw NotebookFailure(message: "Permission requests changed. Reload before applying.")
            }
            let grouped = Dictionary(grouping: choices.filter { selected.contains($0.id) }, by: \.worker)
            // Validate every edited target before changing any worker.
            for values in grouped.values {
                for choice in values {
                    let grant = try normalizedWorkerGrants(choice.grant)
                    guard grant.split(separator: "\n").count == 1 else {
                        throw NotebookFailure(message: "Enter one capability=target per selected permission.")
                    }
                }
                _ = try normalizedWorkerGrants(values.map(\.grant).joined(separator: "\n"))
            }
            for key in grouped.keys.sorted() {
                guard current else { throw CancellationError() }
                let required = grouped[key]!.map(\.grant)
                if key == "@book" {
                    let settings = try await model.bookWorkerSettings()
                    let missing = try missingWorkerGrants(required, from: settings.grants)
                    if !missing.isEmpty { try await model.configureBookWorkerGrants(settings.grants + missing, settings: settings) }
                } else {
                    guard let tab = model.snapshot?.tabs.first(where: { $0.id == key }) else {
                        throw NotebookFailure(message: "A sheet was removed. Reload permissions.")
                    }
                    let settings = try await model.workerSettings(for: tab)
                    let missing = try missingWorkerGrants(required, from: settings.grants)
                    if !missing.isEmpty {
                        try await model.configureWorker(tab, text: ((settings.own_grants ?? settings.grants) + missing).joined(separator: "\n"), settings: settings)
                    }
                }
            }
            choices = []; selected = []; loaded = false
            note = "Permissions applied. Run cells when ready."
        } catch { if current { self.error = error.localizedDescription } }
    }

}

struct NotebookPermissionReviewView: View {
    @ObservedObject var model: NotebookModel
    @StateObject private var controller: NotebookPermissionReviewController
    @Environment(\.dismiss) private var dismiss

    init(model: NotebookModel, controller: NotebookPermissionReviewController? = nil) {
        self.model = model
        _controller = StateObject(wrappedValue: controller ?? NotebookPermissionReviewController(model: model))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Notebook Permissions").font(.title2)
            Text("\(model.snapshot?.title ?? "Notebook") · \(model.remote.isSelected ? model.remote.serverName : "This Mac")")
                .foregroundStyle(.secondary)
            Text("Review missing permissions previously used by this book and required by its installed packages. Edit paths and other targets for this machine before applying.")
                .font(.callout)
            HStack {
                Button("All") { controller.selected = Set(controller.choices.map(\.id)) }
                Button("None") { controller.selected = [] }
                Spacer()
                Text("\(controller.selected.count) selected").foregroundStyle(.secondary)
            }.disabled(controller.busy)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if controller.loaded && controller.choices.isEmpty { Text("No missing permissions.").foregroundStyle(.secondary) }
                    ForEach(controller.choices.indices, id: \.self) { index in
                        let choice = controller.choices[index]
                        HStack(alignment: .top) {
                            Toggle(isOn: Binding(get: { controller.selected.contains(choice.id) }, set: {
                                if $0 { controller.selected.insert(choice.id) } else { controller.selected.remove(choice.id) }
                            })) { Text(choice.title).frame(width: 160, alignment: .leading) }.toggleStyle(.checkbox)
                            TextField("capability=target", text: $controller.choices[index].grant)
                                .font(.system(.body, design: .monospaced)).textFieldStyle(.roundedBorder)
                                .accessibilityLabel("Grant for \(choice.title): \(choice.requested)")
                        }
                    }
                }.padding(4)
            }.frame(minHeight: 140, maxHeight: 330).disabled(controller.busy)
            Text("Existing permissions are preserved. Applying restarts affected workers and also covers their actions and Periodic Work. Choosing None leaves this machine's permissions as they are.")
                .font(.caption).foregroundStyle(.secondary)
            if !controller.note.isEmpty { Text(controller.note).font(.callout).textSelection(.enabled) }
            if let error = controller.error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                Button("Reload") { Task { await controller.load() } }.disabled(controller.busy)
                Spacer()
                if controller.busy { ProgressView().controlSize(.small) }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction).disabled(controller.busy)
                Button("Apply Selected") { Task { await controller.apply() } }
                    .keyboardShortcut(.defaultAction).disabled(!controller.canApply || controller.selected.isEmpty)
            }
        }.padding(24).frame(width: 740)
            .foregroundStyle(NotebookPalette.ink).background(NotebookPalette.canvas)
            .interactiveDismissDisabled(controller.busy)
            .task { await controller.load() }
    }
}

struct NotebookPackageGrantPicker: View {
    let grants: [String]
    @Binding var selected: Set<String>
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Required package grants").font(.headline)
                Spacer()
                Button("All") { selected = Set(grants) }
                Button("None") { selected = [] }
            }
            if grants.isEmpty { Text("No runtime grants declared by installed packages.").font(.caption).foregroundStyle(.secondary) }
            else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(grants, id: \.self) { grant in
                            Toggle(grant, isOn: Binding(get: { selected.contains(grant) }, set: {
                                if $0 { selected.insert(grant) } else { selected.remove(grant) }
                            })).toggleStyle(.checkbox).font(.system(.body, design: .monospaced))
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(3)
                }.frame(height: min(190, CGFloat(grants.count) * 27 + 6))
            }
        }
    }
}

struct NotebookNewSheetView: View {
    @ObservedObject var model: NotebookModel
    @StateObject private var dependencies: NotebookDependencyController
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var selected = Set<String>()
    @State private var inherited: [String] = []
    @State private var loading = true
    @State private var creating = false
    @State private var error: String?
    @State private var createdID: String?
    private let document: UUID
    private let execution: String?
    private var current: Bool { model.documentIdentity == document && model.remote.selected == execution }

    init(model: NotebookModel, name: String) {
        self.model = model; _name = State(initialValue: name)
        document = model.documentIdentity; execution = model.remote.selected
        _dependencies = StateObject(wrappedValue: NotebookDependencyController(model: model))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Sheet").font(.title2)
            TextField("Sheet name", text: $name).textFieldStyle(.roundedBorder).disabled(createdID != nil)
                .accessibilityLabel("New sheet name")
            NotebookPackageGrantPicker(grants: dependencies.inventory.requiredGrants, selected: $selected)
                .disabled(loading || creating)
            if !inherited.isEmpty {
                Text("Already granted by the notebook: " + inherited.joined(separator: ", ") + ". None clears only the additional selections above.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !dependencies.inventory.uncheckedPackages.isEmpty {
                Text("Restore these packages to discover their grants: " + dependencies.inventory.uncheckedPackages.joined(separator: ", "))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                Button("Reload Permissions") { Task { await load() } }.disabled(loading || creating)
                Spacer()
                if loading || creating { ProgressView().controlSize(.small) }
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(creating)
                Button(createdID == nil ? "Create" : "Retry Permissions") { Task { await create() } }
                    .keyboardShortcut(.defaultAction).disabled(loading || creating || !current || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name.unicodeScalars.count > 200 || model.busy || model.remote.busy)
            }
        }.padding(24).frame(width: 610)
            .foregroundStyle(NotebookPalette.ink).background(NotebookPalette.canvas)
            .interactiveDismissDisabled(creating).task { await load() }
    }
    private func load() async {
        loading = true; error = nil
        defer { loading = false }
        await dependencies.load()
        do {
            if let issue = dependencies.error { throw NotebookFailure(message: issue) }
            inherited = try await model.bookWorkerSettings().grants
            guard current else { return }
            selected = Set(try missingWorkerGrants(dependencies.inventory.requiredGrants, from: inherited))
        } catch { self.error = error.localizedDescription }
    }
    private func create() async {
        guard current else { return }
        creating = true; error = nil
        defer { creating = false }
        let id = createdID.map { String($0.dropFirst(6)) } ?? "sheet_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        do {
            try await model.createSheet(name: name, id: id, grants: selected.sorted())
            dismiss()
        } catch {
            if model.snapshot?.tabs.contains(where: { $0.id == "sheet:" + id }) == true { createdID = "sheet:" + id }
            self.error = (createdID == nil ? "" : "Sheet created. Permissions still need to be applied. ") + error.localizedDescription
        }
    }
}

extension NotebookModel {
    @MainActor func createSheet(name: String, id: String, grants: [String]) async throws {
        let identity = documentIdentity, execution = remote.selected
        let text = try normalizedWorkerGrants(grants.joined(separator: "\n"))
        if snapshot?.tabs.contains(where: { $0.id == "sheet:" + id }) != true {
            let success = await withCheckedContinuation { c in
                perform("new_named_sheet", text: name.trimmingCharacters(in: .whitespacesAndNewlines), commandCellID: id) { c.resume(returning: $0) }
            }
            guard success else { throw NotebookFailure(message: error ?? "Could not create sheet.") }
        }
        guard documentIdentity == identity, remote.selected == execution,
              let tab = snapshot?.tabs.first(where: { $0.id == "sheet:" + id }) else { throw CancellationError() }
        if !text.isEmpty {
            if remote.isSelected { _ = try await remote.dependencyRequest("dependencies", synchronizeFiles: true) }
            let settings = try await workerSettings(for: tab)
            guard documentIdentity == identity, remote.selected == execution else { throw CancellationError() }
            try await configureWorker(tab, text: text, settings: settings)
        }
    }
}

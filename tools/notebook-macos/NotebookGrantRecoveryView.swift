import SwiftUI

struct NotebookGrantEdit: Identifiable {
    let requested: String
    let capability: String
    var target: String
    var id: String { requested }
    var grant: String { capability + "=" + target }
    var generalGrant: String { capability + "=*" }

    init(_ grant: String) {
        requested = grant
        let parts = grant.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        capability = String(parts[0]); target = parts.count == 2 ? String(parts[1]) : "*"
    }
    static func validated(_ edits: [Self]) throws -> [String] {
        let grants = try missingWorkerGrants(edits.map(\.grant), from: [])
        let uncovered = try missingWorkerGrants(edits.map(\.requested), from: grants)
        guard uncovered.isEmpty else { throw NotebookFailure(message: "The edited targets do not cover the failed requests: " + uncovered.joined(separator: ", ")) }
        return grants
    }
}

/// The same recovery action is used by environment, cell, board and task errors.
struct NotebookGrantRecoveryButton: View {
    @ObservedObject var model: NotebookModel
    let tab: NotebookTab
    let message: String
    var onRerun: (() -> Void)? = nil
    @State private var request: Request?
    private struct Request: Identifiable {
        let id = UUID()
        let scope: NotebookDependencyController.GrantScope
        let grants: [String]
    }

    var body: some View {
        let grants = notebookRequiredGrants(for: message)
        Group {
            if model.grantUpdateRequiresRerun(for: message, in: tab) {
                HStack(spacing: 10) {
                    Label("Grants applied · rerun required", systemImage: "arrow.clockwise.circle.fill")
                        .font(.caption).foregroundStyle(NotebookPalette.sputnik)
                    if let onRerun {
                        Button("Run Again", action: onRerun).disabled(!model.canRun(tab))
                    }
                }.accessibilityIdentifier("grant-recovery-rerun-\(tab.id)")
            } else if !grants.isEmpty {
                Menu("Add Required Grants…") {
                    Button("This sheet") { request = Request(scope: .selectedSheet, grants: grants) }
                    Button("All current sheets") { request = Request(scope: .currentSheets, grants: grants) }
                    Button("Entire notebook, always") { request = Request(scope: .entireBook, grants: grants) }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityIdentifier("grant-recovery-\(tab.id)")
            }
        }
        .sheet(item: $request) { request in
            NotebookGrantRecoveryView(model: model, tab: tab, grants: request.grants, scope: request.scope)
        }
    }
}

struct NotebookGrantRecoveryView: View {
    @ObservedObject var model: NotebookModel
    @StateObject private var controller: NotebookDependencyController
    @Environment(\.dismiss) private var dismiss
    let grants: [String]
    @State private var loaded = false
    @State private var edits: [NotebookGrantEdit]
    private var editedGrants: [String] { (try? NotebookGrantEdit.validated(edits)) ?? [] }
    private var generalGrants: [String] { Set(edits.map(\.generalGrant)).sorted() }
    private var approval: NotebookDependencyController.GrantApproval? { controller.grantApproval(editedGrants) }
    private var validation: String? {
        do { _ = try NotebookGrantEdit.validated(edits); return nil }
        catch { return error.localizedDescription }
    }

    init(model: NotebookModel, tab: NotebookTab, grants: [String], scope: NotebookDependencyController.GrantScope,
         controller: NotebookDependencyController? = nil) {
        self.model = model; self.grants = grants
        _edits = State(initialValue: grants.map(NotebookGrantEdit.init))
        let controller = controller ?? NotebookDependencyController(model: model)
        controller.workerSheetID = tab.id; controller.grantScope = scope
        _controller = StateObject(wrappedValue: controller)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add Required Grants").font(.title2)
            Text("Add permissions to \(controller.grantTargetDescription).")
            Text(controller.grantScopeDetail).font(.callout).foregroundStyle(.secondary)
            ForEach(edits.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(edits[index].capability + "=").font(.system(.body, design: .monospaced))
                        TextField("Target", text: $edits[index].target)
                            .font(.system(.body, design: .monospaced)).textFieldStyle(.roundedBorder)
                            .accessibilityLabel("Target for " + edits[index].capability)
                        Button("Use *") { edits[index].target = "*" }
                            .accessibilityLabel("Use all targets for " + edits[index].capability)
                    }
                    Text("Failed request: " + edits[index].requested).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }.disabled(controller.busy)
            Button("Grant All Targets (=*)") {
                for index in edits.indices { edits[index].target = "*" }
                apply(generalGrants)
            }
            .disabled(!loaded || !controller.canChange || controller.grantApproval(generalGrants) == nil)
            Text("* allows every target for the listed capabilities within the selected scope.").font(.caption).foregroundStyle(.secondary)
            Text("Applying restarts affected workers and pauses Periodic Work. Run cells again when ready.")
                .font(.caption).foregroundStyle(.secondary)
            if let error = validation ?? controller.error ?? controller.workerGrantsError {
                Text(error).foregroundStyle(.red).textSelection(.enabled)
            } else if let issue = controller.packageGrantIssue(editedGrants) {
                Text(issue).font(.callout).foregroundStyle(.secondary)
            } else if loaded && approval == nil {
                Text("These permissions are already granted. Run the code again.").font(.callout)
            }
            if !controller.canChange && !controller.busy {
                Text("Stop active runs and wait for dependency operations to finish before applying.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button("Reload") { Task { await reload() } }.disabled(controller.busy)
                Spacer()
                if !loaded || controller.busy { ProgressView().controlSize(.small) }
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(controller.busy)
                Button("Add Grants and Restart Workers") {
                    apply(editedGrants)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!loaded || validation != nil || approval == nil || !controller.canChange)
            }
        }
        .padding(24).frame(width: 700)
        .foregroundStyle(NotebookPalette.ink).background(NotebookPalette.canvas)
        .interactiveDismissDisabled(controller.busy)
        .task { await reload() }
    }

    private func reload() async {
        loaded = false
        await controller.refreshWorkerGrants()
        loaded = true
    }
    private func apply(_ grants: [String]) {
        guard loaded, controller.canChange, let approval = controller.grantApproval(grants) else { return }
        Task { if await controller.addExecutionGrants(approval: approval) { dismiss() } }
    }
}

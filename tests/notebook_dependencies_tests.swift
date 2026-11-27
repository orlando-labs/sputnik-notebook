import AppKit
import Foundation
import SwiftUI

@main
struct NotebookDependencyTests {
    struct Failure: Error { let message: String }
    static func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw Failure(message: message) }
    }
    static func testUpdateVersions() throws {
        func catalog(_ versions: [String], yanked: String = "") -> NotebookPackageVersions {
            .init(package_ref: "test/update", versions: versions.map {
                .init(version: $0, yanked: $0 == yanked, shared_installed: nil)
            })
        }
        let versions = catalog(["1.9.0", "4.0.0", "1.10.0", "3.0.0-rc.1"], yanked: "4.0.0")
        try require(versions.update(after: "1.8.0") == "1.10.0", "update compares numeric versions and skips previews and withdrawn releases")
        try require(versions.update(after: "1.10.0") == nil && versions.update(after: "2.0.0") == nil,
            "equal and older stable releases cannot propose a downgrade")
        try require(versions.update(after: "3.0.0-rc.0") == "3.0.0-rc.1", "preview installations can advance to newer previews")
        try require(catalog(["1.0.0+build-2"]).update(after: "1.0.0+build-1") == nil,
            "build metadata does not affect precedence or classify a release as a preview")
        try require(catalog(["1.0.0"]).update(after: "1.0.0-rc.1") == "1.0.0", "stable release supersedes its preview")
        try require(catalog(["1.0.0-rc.2", "1.0.0-rc.10"]).update(after: "1.0.0-rc.1") == "1.0.0-rc.10",
            "preview identifiers use numeric precedence")
        try require(catalog(["1.0.0-alpha", "1.0.0-alpha.1", "1.0.0-beta"]).update(after: "1.0.0-alpha") == "1.0.0-beta",
            "preview identifiers follow semantic version ordering")
        try require(catalog([]).update(after: "1.0.0") == nil && versions.update(after: "") == nil,
            "empty catalogs and invalid installed versions have no update")
    }
    @MainActor static func testGrantRecovery(book: URL, build: URL, root: URL) async throws {
        let nativeError = "Native dependencies require explicit trust before Run. Open Dependencies and grant native execution for this sheet (ffi.call and ffi.load)."
        try require(notebookRequiredGrants(for: nativeError) == ["ffi.call=*", "ffi.load=*"], "native trust errors offer both required grants")
        try require(notebookRequiredGrants(for: "CapabilityError: capability is not granted: fs.read=/data/my models\ncapability is not granted: net.connect=api.example.com:443\ncapability is not granted: fs.read=/data/my models") == ["fs.read=/data/my models", "net.connect=api.example.com:443"], "preserve exact paths and endpoints, deduplicating requests")
        try require(notebookRequiredGrants(for: "native symbol 'model.run' requires --grant ffi.call=model.run (or --grant ffi)") == ["ffi.call=model.run"], "native symbol errors offer the specific symbol without wildcard escalation")
        try require(notebookRequiredGrants(for: "CapabilityError: capability denied: fs.read") == ["fs.read=*"], "support capability denied diagnostics")
        try require(notebookRequiredGrants(for: "CapabilityError: capability grant is missing for net.connect=api.example.com:443") == ["net.connect=api.example.com:443"], "support capability manifest resolution errors")
        for message in ["Permission denied: /data", "Package module 'torch' is unavailable", "TypeError: missing grant", "capability is not granted: bogus", "capability is not granted: fs.read=", "capability is not granted: fs.read/invalid", "native symbol requires --grant ffi.call="] {
            try require(notebookRequiredGrants(for: message).isEmpty, "unrelated and invalid errors cannot propose grants: " + message)
        }
        for scope in NotebookDependencyController.GrantScope.allCases {
            let copy = root.appendingPathComponent("recovery-\(scope.rawValue).sputnikbook")
            try FileManager.default.copyItem(at: book, to: copy)
            // Grant recovery must work without a dependency helper or catalog.
            let model = NotebookModel(workerExecutable: build.appendingPathComponent("sputnik-notebook-worker").path,
                remoteExecutable: root.appendingPathComponent("unavailable-helper").path,
                remoteStorage: root.appendingPathComponent("recovery-settings-\(scope.rawValue)"))
            func action(_ name: String, tab: NotebookTab? = nil, text: String = "") async -> Bool {
                await withCheckedContinuation { c in model.perform(name, tab: tab, text: text) { c.resume(returning: $0) } }
            }
            do {
                let opened = await withCheckedContinuation { c in model.open(url: copy) { c.resume(returning: $0) } }
                try require(opened, model.error ?? "open grant recovery fixture")
                let main = model.snapshot!.tabs.first { $0.id == "sheet:main" }!
                let other = model.snapshot!.tabs.first { $0.id == "sheet:other" }!
                try await model.configureWorker(main, text: "time.now=*", settings: model.workerSettings(for: main))
                model.editSource("from system import cmd\ncmd\"/usr/bin/printf recovered\".output\n", cell: other.cells[0], tab: other)
                _ = await action("run_all", tab: other)
                let failed = model.snapshot!.tabs.first { $0.id == other.id }!
                let required = notebookRequiredGrants(for: failed.cells[0].error)
                try require(required == ["process.spawn=/usr/bin/printf"], "real worker denial supplies the exact missing grant")
                model.selectTab(main)
                let controller = NotebookDependencyController(model: model)
                controller.workerSheetID = other.id; controller.grantScope = scope
                await controller.refreshWorkerGrants()
                let approval = controller.grantApproval(required)!
                if scope == .selectedSheet {
                    var native = other; native.environment_error = nativeError
                    try await captureGrantRecovery(AnyView(NotebookExecutionErrorsView(model: model, tab: native)), build: build, name: "grant-recovery-native-error", height: 160)
                    try await captureGrantRecovery(AnyView(NotebookGrantRecoveryView(model: model, tab: other, grants: required, scope: scope)), build: build, name: "grant-recovery-review", height: 330)
                    model.dependencyOperationActive = true
                    await controller.addExecutionGrants(approval: approval)
                    model.dependencyOperationActive = false
                    let unchanged = try await model.workerSettings(for: other)
                    try require(controller.error != nil && unchanged.grants.isEmpty, "overlapping dependency operations cannot mutate workers")
                }
                await controller.addExecutionGrants(approval: approval)
                try require(controller.error == nil, controller.error ?? "apply error recovery grants")
                let resolved = model.snapshot!.tabs.first { $0.id == other.id }!
                try require(resolved.cells[0].error == failed.cells[0].error && !model.executionIssues(in: resolved).isEmpty &&
                            model.grantUpdateRequiresRerun(for: resolved.cells[0].error, in: resolved),
                    "successful grant application preserves the error and marks it as awaiting rerun")
                let ownMain = try await model.workerSettings(for: main)
                let ownOther = try await model.workerSettings(for: other)
                let bookSettings = try await model.bookWorkerSettings()
                try require(ownMain.grants.contains("time.now=*"), "recovery preserves existing permissions")
                try require(ownOther.grants.contains(required[0]), "recovery targets the failing sheet even when another editor is active")
                try require(ownMain.grants.contains(required[0]) == (scope != .selectedSheet), "only the requested scope receives the additional permission")
                try require(bookSettings.grants == (scope == .entireBook ? required : []), "only entire-book scope saves persistent defaults")
                _ = await action("run_all", tab: other)
                try require(model.snapshot!.tabs.first { $0.id == other.id }!.cells[0].ok, "rerunning succeeds after recovery")
                let created = await action("new_sheet", text: "future")
                try require(created, model.error ?? "create future sheet")
                let future = model.activeTab!
                let futureSettings = try await model.workerSettings(for: future)
                try require(futureSettings.grants == (scope == .entireBook ? required : []), "future sheets inherit only the persistent book choice")
                _ = await action("save_all")
                let reopened = await withCheckedContinuation { c in model.open(url: copy) { c.resume(returning: $0) } }
                try require(reopened, model.error ?? "reopen recovery fixture")
                let reopenedFuture = try await model.workerSettings(for: model.snapshot!.tabs.first { $0.id == future.id }!)
                try require(reopenedFuture.grants == futureSettings.grants, "scope survives reopening without changing future-sheet inheritance")
                await withCheckedContinuation { c in model.shutdown { c.resume() } }
            } catch {
                await withCheckedContinuation { c in model.shutdown { c.resume() } }
                throw error
            }
        }
        try await testEditedGrantRecovery(book: book, build: build, root: root)
    }
    @MainActor static func testEditedGrantRecovery(book: URL, build: URL, root: URL) async throws {
        let copy = root.appendingPathComponent("edited-grants.sputnikbook")
        try FileManager.default.copyItem(at: book, to: copy)
        let resources = copy.appendingPathComponent("resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: resources.appendingPathComponent("input.bin"))
        let module = "package helpers\nexport write_probe, metadata_probe\ndef write_probe(): fs.write_text(\"resources/result.json\", \"done\")\ndef metadata_probe(): fs.exists?(\"resources/input.bin\")\n"
        try Data(module.utf8).write(to: copy.appendingPathComponent("helpers.s"))
        let project = copy.appendingPathComponent("project.json")
        var document = try JSONSerialization.jsonObject(with: Data(contentsOf: project)) as! [String: Any]
        var sheets = document["sheets"] as! [[String: Any]]
        sheets[0]["cells"] = [
            ["id": "1", "kind": "code", "mode": "manual", "source": "from helpers import write_probe\nwrite_probe()\n"],
            ["id": "3", "kind": "code", "mode": "manual", "source": "from helpers import metadata_probe\nmetadata_probe()\n"],
            ["id": "4", "kind": "code", "mode": "manual", "source": "raise ValueError(\"keep this failure\")\n"]
        ]
        document["sheets"] = sheets
        try JSONSerialization.data(withJSONObject: document).write(to: project)
        let model = NotebookModel(workerExecutable: build.appendingPathComponent("sputnik-notebook-worker").path,
            remoteExecutable: root.appendingPathComponent("no-dependency-helper").path,
            remoteStorage: root.appendingPathComponent("edited-grants-settings"))
        func action(_ name: String, tab: NotebookTab) async -> Bool {
            await withCheckedContinuation { c in model.perform(name, tab: tab) { c.resume(returning: $0) } }
        }
        func messages() -> String { model.executionIssues(in: model.snapshot!.tabs.first { $0.id == "sheet:main" }!).map(\.message).joined(separator: "\n") }
        do {
            let opened = await withCheckedContinuation { c in model.open(url: copy) { c.resume(returning: $0) } }
            try require(opened, model.error ?? "open edited grants fixture")
            let main = model.activeTab!
            _ = await action("run_all", tab: main)
            try require(messages().contains("fs.write=resources/result.json") && messages().contains("fs.metadata=resources/input.bin") && messages().contains("keep this failure"), "real module errors expose both scoped permissions and an unrelated failure: " + messages())
            let writeMessage = model.executionIssues(in: model.activeTab!).first { $0.message.contains("fs.write=") }!.message
            let metadataMessage = model.executionIssues(in: model.activeTab!).first { $0.message.contains("fs.metadata=") }!.message
            let originalMessages = messages()
            let controller = NotebookDependencyController(model: model)
            controller.workerSheetID = main.id
            await controller.refreshWorkerGrants()
            var write = NotebookGrantEdit("fs.write=resources/result.json")
            for target in ["", "resources/other.json", "*\nfs.read=*"] {
                write.target = target
                var rejected = false
                do { _ = try NotebookGrantEdit.validated([write]) } catch { rejected = true }
                try require(rejected, "invalid or unrelated target edits cannot be applied: " + target)
            }
            write.target = "*"
            let wildcard = try NotebookGrantEdit.validated([write])
            try require(wildcard == ["fs.write=*"], "a general grant retains its original capability")
            try await captureGrantRecovery(AnyView(NotebookGrantRecoveryView(model: model, tab: main, grants: [write.requested], scope: .selectedSheet)), build: build, name: "grant-recovery-editable-targets", height: 410)
            await controller.addExecutionGrants(approval: controller.grantApproval(wildcard)!)
            try require(controller.error == nil, controller.error ?? "apply wildcard grant")
            let settings = try await model.workerSettings(for: main)
            try require(settings.grants == wildcard && !FileManager.default.fileExists(atPath: resources.appendingPathComponent("result.json").path), "store the wildcard without replaying the denied write")
            try require(messages() == originalMessages && model.grantUpdateRequiresRerun(for: writeMessage, in: main) && !model.grantUpdateRequiresRerun(for: metadataMessage, in: main), "preserve all errors and mark only the granted one as awaiting rerun")
            _ = await action("select", tab: main)
            try require(messages() == originalMessages && model.grantUpdateRequiresRerun(for: writeMessage, in: main), "later snapshots keep both the error and its applied-grant status")
            let helper = model.snapshot!.tabs.first { $0.kind == "module" }!
            try require(model.sourceDiagnostics(for: helper.cells[0], in: helper).contains { $0.message.contains("fs.write=") }, "keep the module source highlight until rerun")
            var metadata = NotebookGrantEdit("fs.metadata=resources/input.bin")
            metadata.target = "resources"
            controller.grantScope = .entireBook
            await controller.refreshWorkerGrants()
            await controller.addExecutionGrants(approval: controller.grantApproval(try NotebookGrantEdit.validated([metadata]))!)
            try require(controller.error == nil && messages() == originalMessages && model.grantUpdateRequiresRerun(for: metadataMessage, in: main) && model.grantUpdateRequiresRerun(for: writeMessage, in: main) && !model.grantUpdateRequiresRerun(for: "ValueError: keep this failure", in: main), controller.error ?? "book grants combine with sheet grants and update the status without hiding any failures")
            try await captureGrantRecovery(AnyView(NotebookExecutionErrorsView(model: model, tab: model.activeTab!)), build: build, name: "grant-recovery-awaiting-rerun", height: 300)
            _ = await action("run_all", tab: main)
            let executed = model.snapshot!.tabs.first { $0.id == main.id }!
            try require(executed.cells[0].ok && executed.cells[1].ok && !executed.cells[2].ok && !messages().contains("CapabilityError"), "successful rerun removes the old grant errors and preserves the unrelated failure")
            let latest = try await model.workerSettings(for: main)
            try await model.configureWorker(main, text: "fs.metadata=resources", settings: latest)
            _ = await action("run_all", tab: main)
            try require(messages().contains("fs.write=resources/result.json") && !model.grantUpdateRequiresRerun(for: writeMessage, in: main), "a new denial after revocation is active again")
            await withCheckedContinuation { c in model.shutdown { c.resume() } }
        } catch {
            await withCheckedContinuation { c in model.shutdown { c.resume() } }
            throw error
        }
    }
    @MainActor static func captureGrantRecovery(_ content: AnyView, build: URL, name: String, height: CGFloat) async throws {
        let view = NSHostingView(rootView: content.background(NotebookPalette.canvas))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = view
        defer { window.close() }
        try await Task.sleep(nanoseconds: 400_000_000)
        view.layoutSubtreeIfNeeded()
        if let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: build.appendingPathComponent(name + ".png"))
        }
    }
    @MainActor static func capture(_ model: NotebookModel, _ controller: NotebookDependencyController, _ build: URL, ecosystem: String = "Sputnik", name: String) async throws {
        let view = NSHostingView(rootView: NotebookDependenciesView(model: model, initialEcosystem: ecosystem, controller: controller))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 690), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = view
        defer { window.close() }
        try await Task.sleep(nanoseconds: 600_000_000)
        view.layoutSubtreeIfNeeded()
        if let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: build.appendingPathComponent(name + ".png"))
        }
    }
    @MainActor static func testWorkerSheetSelection(_ model: NotebookModel) async throws {
        let original = model.snapshot!
        defer { model.snapshot = original; model.selectedBoardID = nil }
        let main = original.tabs.first { $0.id == "sheet:main" }!
        let module = original.tabs.first { $0.kind == "module" }!
        let required = NotebookDependencyController.nativeWorkerGrants
        try require(NotebookDependencyController(model: model).executionTab?.id == main.id, "default to the active sheet")
        model.selectedBoardID = "dashboard"
        try require(NotebookDependencyController(model: model).executionTab?.id == "sheet:other", "default to the active board's controller sheet")
        model.selectedBoardID = nil
        func focusModule(in tabs: [NotebookTab]) {
            model.snapshot = NotebookSnapshot(title: original.title, path: original.path, selected_tab: module.id,
                modified_count: original.modified_count, environment_generation: original.environment_generation, tabs: tabs)
        }
        focusModule(in: [main, module])
        let single = NotebookDependencyController(model: model)
        try require(single.executionTab?.id == main.id, "opening from a module selects the notebook's only sheet")
        await single.refreshWorkerGrants()
        try require(single.missingPackageGrants(required) != nil, "check the only sheet's permissions without closing Dependencies")
        focusModule(in: original.tabs)
        let multiple = NotebookDependencyController(model: model)
        try require(multiple.executionTab == nil && multiple.packageGrantIssue(required)?.contains("Choose a sheet") == true,
            "opening from a module with multiple sheets explains the required choice")
        multiple.workerSheetID = main.id
        await multiple.refreshWorkerGrants()
        try require(multiple.packageGrantIssue(required) == nil, "choosing a sheet checks its permissions")
        multiple.workerSheetID = "sheet:other"
        try require(multiple.missingPackageGrants(required) == nil, "changing the sheet immediately invalidates its permission snapshot")
        await multiple.refreshWorkerGrants()
        try require(multiple.executionTab?.id == "sheet:other" && multiple.packageGrantIssue(required) == nil,
            "check the chosen sheet independently of the active editor")
        multiple.workerSheetID = module.id
        try require(multiple.executionTab == nil, "a module cannot be used as the permission target")
        focusModule(in: [module])
        let empty = NotebookDependencyController(model: model)
        try require(empty.packageGrantIssue(required)?.contains("Create a sheet") == true, "explain how to continue when the notebook has no sheets")
        try require(empty.packageGrantIssue([]) == nil && empty.missingPackageGrants([]) == [], "packages without runtime permissions do not require a sheet")
    }
    @MainActor static func testGrantScopes(book: URL, build: URL, root: URL) async throws {
        let copy = root.appendingPathComponent("permission-scopes.sputnikbook")
        try FileManager.default.copyItem(at: book, to: copy)
        let storage = root.appendingPathComponent("scope-settings")
        let model = NotebookModel(workerExecutable: build.appendingPathComponent("sputnik-notebook-worker").path,
            remoteExecutable: build.appendingPathComponent("notebook-macos/sputnik-notebook-remote").path, remoteStorage: storage)
        func action(_ name: String, tab: NotebookTab? = nil, text: String = "") async -> Bool {
            await withCheckedContinuation { c in model.perform(name, tab: tab, text: text) { c.resume(returning: $0) } }
        }
        do {
            let opened = await withCheckedContinuation { c in model.open(url: copy) { c.resume(returning: $0) } }
            try require(opened, model.error ?? "open permission scopes fixture")
            let controller = NotebookDependencyController(model: model)
            await controller.load()
            let main = model.activeTab!
            let initial = try await model.workerSettings(for: main)
            try await model.configureWorker(main, text: "time.now=*", settings: initial)
            let required = ["process.spawn=/usr/bin/printf"]
            controller.grantScope = .currentSheets
            await controller.refreshWorkerGrants()
            let currentApproval = controller.grantApproval(required)!
            controller.grantScope = .entireBook
            await controller.addPackageGrants(approval: currentApproval)
            try require(controller.error != nil, "a current-sheets confirmation cannot authorize persistent notebook grants")
            controller.grantScope = .currentSheets
            await controller.refreshWorkerGrants()
            await controller.addPackageGrants(approval: controller.grantApproval(required)!)
            try require(controller.error == nil, controller.error ?? "grant current sheets")
            for tab in controller.workerSheets {
                let settings = try await model.workerSettings(for: tab)
                try require(settings.grants.contains(required[0]), "grant every existing sheet")
            }
            let noDefaults = try await model.bookWorkerSettings()
            try require(noDefaults.grants.isEmpty, "current-sheets scope does not save future defaults")
            try await capture(model, controller, build, name: "dependency-editor-current-sheets")
            let created = await action("new_sheet", text: "future")
            try require(created, model.error ?? "create a future sheet")
            let future = model.activeTab!
            let futureSettings = try await model.workerSettings(for: future)
            try require(futureSettings.grants.isEmpty, "current-sheets scope does not grant a later sheet")
            let source = "from system import cmd\ncmd\"/usr/bin/printf book-permission\".output\n"
            model.editSource(source, cell: future.cells[0], tab: future)
            _ = await action("run_all", tab: future)
            try require(model.activeTab?.cells[0].ok == false, "future sheet cannot spawn under current-sheets scope")
            controller.grantScope = .entireBook
            await controller.refreshWorkerGrants()
            await controller.addPackageGrants(approval: controller.grantApproval(required)!)
            try require(controller.error == nil, controller.error ?? "save persistent notebook grants")
            let persistent = try await model.bookWorkerSettings()
            try require(persistent.grants == required, "save book defaults independently of individual grants")
            let nextCreated = await action("new_sheet", text: "future_always")
            try require(nextCreated, model.error ?? "create a sheet after saving book permissions")
            let next = model.activeTab!
            model.editSource(source, cell: next.cells[0], tab: next)
            let ran = await action("run_all", tab: next)
            try require(ran && model.activeTab?.cells[0].ok == true && model.activeTab?.cells[0].result.contains("book-permission") == true,
                "new workers actually execute with inherited notebook permissions")
            let saved = await action("save_all")
            try require(saved, model.error ?? "save future sheets")
            try await capture(model, controller, build, name: "dependency-editor-entire-book")
            let reopened = await withCheckedContinuation { c in model.open(url: copy) { c.resume(returning: $0) } }
            try require(reopened, model.error ?? "reopen notebook permission fixture")
            let inherited = try await model.workerSettings(for: model.snapshot!.tabs.first { $0.id == next.id }!)
            try require(inherited.inherited_grants == required && inherited.own_grants == [], "book grants survive reopening and remain inherited")
            let defaults = try await model.bookWorkerSettings()
            try await model.configureBookWorkerGrants([], settings: defaults)
            let revoked = try await model.workerSettings(for: model.snapshot!.tabs.first { $0.id == next.id }!)
            try require(revoked.grants.isEmpty, "revoking book defaults removes inherited access")
            let preserved = try await model.workerSettings(for: main)
            try require(Set(preserved.grants) == ["time.now=*", required[0]], "book defaults preserve grants added to the original current sheets")
            await withCheckedContinuation { c in model.shutdown { c.resume() } }
        } catch {
            await withCheckedContinuation { c in model.shutdown { c.resume() } }
            throw error
        }
    }
    @MainActor static func testPermissionHandoff(book: URL, build: URL, root: URL) async throws {
        let source = root.appendingPathComponent("handoff-source.sputnikbook")
        let destination = root.appendingPathComponent("handoff-receiver.sputnikbook")
        try FileManager.default.copyItem(at: book, to: source)
        let sender = NotebookModel(workerExecutable: build.appendingPathComponent("sputnik-notebook-worker").path,
            remoteExecutable: build.appendingPathComponent("sputnik-notebook-remote").path, remoteStorage: root.appendingPathComponent("sender-settings"))
        let receiver = NotebookModel(workerExecutable: build.appendingPathComponent("sputnik-notebook-worker").path,
            remoteExecutable: build.appendingPathComponent("sputnik-notebook-remote").path, remoteStorage: root.appendingPathComponent("receiver-settings"))
        do {
            let opened = await withCheckedContinuation { c in sender.open(url: source) { c.resume(returning: $0) } }
            try require(opened, sender.error ?? "open handoff sender")
            let main = sender.snapshot!.tabs.first { $0.id == "sheet:main" }!
            let other = sender.snapshot!.tabs.first { $0.id == "sheet:other" }!
            try await sender.configureBookWorkerGrants(["time.now=*"], settings: sender.bookWorkerSettings())
            try await sender.configureWorker(main, text: "process.spawn=/usr/bin/printf", settings: sender.workerSettings(for: main))
            try await sender.configureWorker(other, text: "fs.read=/old-machine/models", settings: sender.workerSettings(for: other))
            let requests = try NotebookPermissionRequests.read(from: source)
            try require(requests.workers["@book"] == ["time.now=*"] && requests.workers[main.id] == ["process.spawn=/usr/bin/printf"],
                "handoff stores book and sheet requests separately in the book")
            try require(requests.workers.keys.allSatisfy { !$0.hasPrefix("@environment:") }, "handoff excludes environment paths")
            var incomplete = NotebookPermissionRequests()
            incomplete.workers[main.id] = ["process.spawn=/outdated/path"]
            try incomplete.write(to: source)
            let reopened = await withCheckedContinuation { c in sender.open(url: source) { c.resume(returning: $0) } }
            try require(reopened, sender.error ?? "reopen legacy local grants")
            let migrated = try NotebookPermissionRequests.read(from: source)
            try require(migrated.workers == requests.workers, "opening automatically reconciles existing grants even when the book already contains an incomplete record")
            try await sender.configureWorker(other, text: "", settings: sender.workerSettings(for: other))
            let revoked = try NotebookPermissionRequests.read(from: source)
            try require(revoked.workers[other.id] == [], "revocation is immediately saved in the book")
            try await sender.configureWorker(other, text: "fs.read=/old-machine/models", settings: sender.workerSettings(for: other))
            try FileManager.default.copyItem(at: source, to: destination)
            let copied = try NotebookPermissionRequests.read(from: destination)
            try require(copied.workers == requests.workers,
                "copying an open book carries its latest grants without preparing handoff, saving or closing")
            await withCheckedContinuation { c in sender.shutdown { c.resume() } }
            let received = await withCheckedContinuation { c in receiver.open(url: destination) { c.resume(returning: $0) } }
            try require(received, receiver.error ?? "open received book")
            let receivedMain = receiver.snapshot!.tabs.first { $0.id == main.id }!
            let receivedOther = receiver.snapshot!.tabs.first { $0.id == other.id }!
            let before = try await receiver.workerSettings(for: receivedMain)
            try require(before.grants.isEmpty, "opening a transferred book never grants its requested permissions")
            for _ in 0..<100 where !receiver.showPermissionReview { try await Task.sleep(nanoseconds: 20_000_000) }
            try require(receiver.showPermissionReview, "a new host automatically offers permission review")
            let review = NotebookPermissionReviewController(model: receiver)
            await review.load()
            try require(review.error == nil && review.choices.count == 3, review.error ?? "collect all missing grants in one review")
            review.selected = []
            await review.apply()
            let none = try await receiver.workerSettings(for: receivedMain)
            try require(none.grants.isEmpty, "None leaves workers without new grants")
            review.selected = Set(review.choices.filter { $0.worker == main.id }.map(\.id))
            await review.apply()
            try require(review.error == nil, review.error ?? "apply one selected sheet's grants")
            let one = try await receiver.workerSettings(for: receivedMain)
            let untouched = try await receiver.workerSettings(for: receivedOther)
            try require(one.grants == ["process.spawn=/usr/bin/printf"] && untouched.grants.isEmpty,
                "partial selection preserves sheet boundaries and does not grant book defaults")
            await review.load()
            let index = review.choices.firstIndex { $0.worker == other.id }!
            review.choices[index].grant = "fs.read=/new-machine/models"
            review.selected = Set(review.choices.map(\.id))
            await review.apply()
            try require(review.error == nil, review.error ?? "apply remaining permissions together")
            let updated = try await receiver.workerSettings(for: receivedOther)
            try require(Set(updated.grants) == ["time.now=*", "fs.read=/new-machine/models"], "handoff can remap machine-specific targets")
            let previous = try await receiver.workerSettings(for: receivedMain)
            try require(Set(previous.grants) == ["time.now=*", "process.spawn=/usr/bin/printf"], "book grants preserve individual sheet grants")
            receiver.editSource("from system import cmd\ncmd\"/usr/bin/printf handoff-granted\".output\n", cell: receivedMain.cells[0], tab: receivedMain)
            let ran = await withCheckedContinuation { c in receiver.perform("run_all", tab: receivedMain) { c.resume(returning: $0) } }
            try require(ran && receiver.snapshot!.tabs.first { $0.id == main.id }!.cells[0].result.contains("handoff-granted"),
                "reviewed permissions reach the actual worker")
            // Inventory reads declarations, including native trust, without loading code.
            let package = destination.appendingPathComponent("packages/permission-probe/1.0.0/source")
            try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
            try Data("sputnik.package.index.v2\npermission-probe\n1.0.0\nsha256:fixture\nsource\npermission_probe\n".utf8).write(to: package.appendingPathComponent("modules.index"))
            let manifest: [String: Any] = ["capabilities": [["name": "net.connect", "target": "api.example.com:443", "flags": 0]], "native_extensions": [["name": "fixture"]]]
            try JSONSerialization.data(withJSONObject: manifest).write(to: package.appendingPathComponent("manifest.json"))
            let dependencies = NotebookDependencyController(model: receiver)
            await dependencies.load()
            try require(dependencies.error == nil, dependencies.error ?? "read installed permission declarations")
            try require(Set(dependencies.inventory.requiredGrants) == ["net.connect=api.example.com:443", "ffi.call=*", "ffi.load=*"],
                "new sheet grant choices include scoped capabilities and native grants from installed packages")
            await review.load()
            try require(review.choices.count == 6 && Set(review.choices.map(\.worker)) == [main.id, other.id],
                "dependency recovery offers package grants for every sheet together")
            // Invalid target edits must be rejected before any sheet changes.
            review.choices[review.choices.count - 1].grant = "unknown.permission=*"
            await review.apply()
            try require(review.error != nil, "reject invalid edited permissions")
            let unchanged = try await receiver.workerSettings(for: receivedMain)
            try require(!unchanged.grants.contains("ffi.call=*"), "validate the whole selection before applying any grants")
            for (id, grants) in [("all_packages", dependencies.inventory.requiredGrants), ("no_packages", []), ("some_packages", ["net.connect=api.example.com:443"])] {
                try await receiver.createSheet(name: id, id: id, grants: grants)
                let tab = receiver.snapshot!.tabs.first { $0.id == "sheet:" + id }!
                let settings = try await receiver.workerSettings(for: tab)
                try require(Set(settings.own_grants ?? []) == Set(grants) && settings.inherited_grants == ["time.now=*"],
                    "new sheet applies exactly the selected grants while retaining book inheritance: " + id)
                try await receiver.createSheet(name: id, id: id, grants: grants)
                try require(receiver.snapshot!.tabs.filter { $0.id == tab.id }.count == 1, "retrying creation cannot duplicate a sheet")
            }
            await review.load()
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: 500), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let view = NSHostingView(rootView: NotebookPermissionReviewView(model: receiver, controller: review)); window.contentView = view
            try await Task.sleep(nanoseconds: 600_000_000); view.layoutSubtreeIfNeeded()
            if let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])?.write(to: build.appendingPathComponent("permission-handoff-review.png"))
            }
            window.close()
            await withCheckedContinuation { c in receiver.shutdown { c.resume() } }
        } catch {
            await withCheckedContinuation { c in sender.shutdown { c.resume() } }
            await withCheckedContinuation { c in receiver.shutdown { c.resume() } }
            throw error
        }
    }
    @MainActor static func testRemoteAutomaticPermissionStorage(_ model: NotebookModel) async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let endpoint = environment["SPUTNIK_TEST_PERMISSION_URL"], let token = environment["SPUTNIK_TEST_PERMISSION_TOKEN"] else { return }
        let root = URL(fileURLWithPath: model.snapshot!.path)
        func ready() async throws {
            for _ in 0..<1000 {
                if let error = model.error { throw NotebookFailure(message: error) }
                if model.remote.connected && !model.remote.busy { return }
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            throw NotebookFailure(message: "Remote permission test did not become ready.")
        }
        var server = NotebookServer(); server.name = "Permission storage"; server.ssh = false; server.url = endpoint
        try model.remote.addServer(server, token: String(contentsOfFile: token).trimmingCharacters(in: .whitespacesAndNewlines))
        model.remote.choose(server.id)
        try await ready()
        let bookSettings = try await model.remote.bookWorkerSettings()
        try await model.remote.configureBookWorkerGrants(["time.now=*"], settings: bookSettings)
        let book = try NotebookPermissionRequests.read(from: root)
        try require(book.workers["@book"] == ["time.now=*"], "direct remote grant changes are saved immediately without a handoff action")
        try await ready()
        let settings = try await model.remote.workerSettings(sheet: "main")
        try await model.remote.configureWorker(sheet: "main", grants: ["process.spawn=/usr/bin/printf"], environmentDirectory: "", settings: settings)
        let worker = try NotebookPermissionRequests.read(from: root)
        try require(worker.workers["sheet:main"] == ["process.spawn=/usr/bin/printf"], "remote persistence retains sheet scope separately from book grants")
        try await ready()
        model.remote.sync()
        try await ready()
        model.remote.detach()
        try FileManager.default.removeItem(at: root.appendingPathComponent(NotebookPermissionRequests.filename))
        model.remote.reconnect()
        try await ready()
        let captured = try NotebookPermissionRequests.read(from: root)
        try require(captured.workers["@book"] == ["time.now=*"] && captured.workers["sheet:main"] == ["process.spawn=/usr/bin/printf"],
            "reconnecting automatically captures grants created before portable storage existed")
        let current = try await model.remote.workerSettings(sheet: "main")
        try await model.remote.configureWorker(sheet: "main", grants: [], environmentDirectory: "", settings: current)
        let revoked = try NotebookPermissionRequests.read(from: root)
        try require(revoked.workers["sheet:main"] == [] && revoked.workers["@book"] == ["time.now=*"], "remote revocation is saved automatically without altering book scope")
        print("PASS automatic remote permission storage, reconnection and revocation")
    }
    @MainActor static func testCatalog(_ controller: NotebookDependencyController, model: NotebookModel, build: URL) async throws {
        controller.packageName = "editor-probe"
        await controller.findPackageVersions()
        try require(controller.catalogError == nil, controller.catalogError ?? "find versions")
        try require(controller.packageCatalog?.latest == "1.1.0" && controller.packageVersion == "1.1.0", "select latest stable, excluding yanked releases")
        try require(controller.registryVariant == "source" && controller.canInstallRegistryPackage, "recommend a compatible portable build")
        try require(controller.selectedPackageVariant?.host_selection.allow_native == false, "portable packages do not need native consent")
        try require(controller.selectedPackageVariant?.install_options?.first?.name == "fixture-directory",
            "package manifest describes the parameter form")
        try require(controller.registryPackageGrants == ["fs.read=/package-fixture"], "show the declared package grant")
        let active = model.activeTab!
        let activeSettings = try await model.workerSettings(for: active)
        controller.workerSheetID = ""
        try require(controller.registryInstallIssue?.contains("Choose a sheet") == true, "explain why install is unavailable without a permission target")
        try await capture(model, controller, build, name: "dependency-editor-choose-sheet")
        let tab = model.snapshot!.tabs.first { $0.id == "sheet:other" }!
        controller.workerSheetID = tab.id
        await controller.refreshWorkerGrants()
        try require(controller.registryInstallIssue == nil && model.activeTab?.id == active.id,
            "choose the permission target inside Dependencies without changing the editor tab")
        await controller.installRegistryPackage(approval: .init(tab: active, missing: controller.registryPackageGrants))
        try require(controller.error != nil && controller.inventory.packages.isEmpty, "a confirmation for another sheet cannot authorize installation")
        let previous = try await model.workerSettings(for: tab)
        try await model.configureWorker(tab, text: "time.now=*", settings: previous)
        await controller.addPackageGrants(controller.registryPackageGrants, to: tab)
        let updated = try await model.workerSettings(for: tab)
        try require(Set(updated.grants) == ["time.now=*", "fs.read=/package-fixture"], "add package grants without replacing existing grants")
        let missing = try missingWorkerGrants(["fs.read=/data/models", "ffi.load=*"], from: ["fs.read=/data"])
        try require(missing == ["ffi.load=*"] && workerGrantCatalog().contains("workflow.persist"), "respect grant scopes and load the canonical catalogue")
        try require(controller.inventory.packages.isEmpty && !model.dependencyOperationActive, "discovery never installs or takes worker ownership")
        try await capture(model, controller, build, name: "dependency-editor-registry")
        controller.packageVersion = "0.9.0"
        try require(!controller.canInstallRegistryPackage && controller.packageBuilds == nil, "changing version invalidates stale variants immediately")
        await controller.findPackageVariants()
        try require(controller.catalogError == nil && controller.registryVariant.isEmpty && !controller.canInstallRegistryPackage, "disable installation when no build is compatible")
        controller.packageVersion = "1.0.0"
        await controller.findPackageVariants()
        try require(controller.catalogError == nil && controller.registryVariant == "source", "reload builds for an older exact version")
        controller.registryVariant = "foreign"
        try require(!controller.canInstallRegistryPackage, "incompatible build cannot be installed")
        controller.registryVariant = "source"
        controller.registryInstallValues["fixture-directory"] = build.path
        // Local-install settings must not override the selected registry build.
        controller.packageBackend = "cuda"; controller.packageBundle = "sdk"; controller.packageVariant = "wrong-local-variant"
        try await model.configureWorker(tab, text: "time.now=*", settings: updated)
        await controller.refreshWorkerGrants()
        try require(controller.missingPackageGrants(controller.registryPackageGrants) == ["fs.read=/package-fixture"], "show the missing scoped grant")
        try await capture(model, controller, build, name: "dependency-editor-add-grants")
        await controller.installRegistryPackage()
        try require(controller.error != nil && controller.inventory.packages.isEmpty, "do not install with unconfirmed missing grants")
        // A book copied from another Mac can contain shared references to its old store.
        let book = URL(fileURLWithPath: model.snapshot!.path)
        let staleReference = book.appendingPathComponent("packages/test/editor-probe/1.0.0/source")
        let missingPackage = book.deletingLastPathComponent().appendingPathComponent("old-store/test/editor-probe/1.0.0/source")
        try FileManager.default.createDirectory(at: staleReference.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: staleReference, withDestinationURL: missingPackage)
        await controller.load()
        guard let missingDependency = controller.inventory.packages.first(where: \.isMissing) else {
            throw Failure(message: controller.error ?? "show the missing shared package reference")
        }
        try require(missingDependency.name == "test/editor-probe" && missingDependency.version == "1.0.0", "retain the missing package identity and version")
        await controller.findPackageVersions(for: missingDependency)
        try require(controller.packageName == missingDependency.name && controller.packageVersion == "1.0.0" && controller.registryVariant == "source",
            "find the exact missing release and select a compatible build")
        controller.registryInstallValues["fixture-directory"] = build.path
        let installing = Task { await controller.installRegistryPackage(approval: .init(tab: tab, missing: ["fs.read=/package-fixture"])) }
        for _ in 0..<80 {
            if controller.progress.fraction == 0 { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        try require(controller.busy && model.dependencyOperationActive && controller.operationStartedAt != nil,
                    "installation keeps UI ownership and exposes elapsed time while downloading")
        try require(controller.progress.fraction == 0 && controller.log.contains("Downloading test/editor-probe@1.0.0"),
                    "piped SDK progress reaches the dependency editor before installation completes")
        try await capture(model, controller, build, name: "dependency-editor-installing")
        await installing.value
        try require(controller.error == nil, controller.error ?? "install selected registry build")
        try require(controller.log.contains("100%") && controller.log.contains("Dependency operation completed."), "retain final download and installation output")
        try require(!controller.busy && controller.operationStartedAt == nil, "completed install clears progress ownership")
        try require(controller.missingPackageGrants(controller.registryPackageGrants) == [], "combined install adds the grant and refreshes the status")
        let combined = try await model.workerSettings(for: tab)
        try require(Set(combined.grants) == ["time.now=*", "fs.read=/package-fixture"], "combined install preserves the worker's other grants")
        let unchanged = try await model.workerSettings(for: active)
        try require(unchanged.grants == activeSettings.grants, "combined install only adds grants to the selected sheet")
        try require(controller.inventory.packages.count == 1 && controller.inventory.packages.first?.isMissing == false && controller.inventory.packages.first?.version == "1.0.0" && controller.inventory.packages.first?.variant == "source", "replace the missing reference with the installed version and variant")
        await controller.findPackageVariants()
        try require(controller.reusesSharedPackage, "catalog offers the already installed shared build")
        await controller.installRegistryPackage()
        try require(controller.error == nil, controller.error ?? "reuse the shared registry build")
        let installed = controller.inventory.packages.first!
        let references = try Data(contentsOf: book.appendingPathComponent("packages/dependencies.index"))
        controller.packageName = "unrelated draft"
        await controller.checkPackageUpdate(installed)
        try require(controller.packageUpdates[installed.id] == .available("1.1.0"), "row check finds a newer stable release")
        try require(controller.packageName == "unrelated draft" && controller.packageBuilds == nil &&
                    controller.inventory.packages.count == 1 && !model.dependencyOperationActive && !controller.catalogBusy,
            "update discovery preserves the install form and never takes worker ownership or installs")
        let checkedReferences = try Data(contentsOf: book.appendingPathComponent("packages/dependencies.index"))
        try require(checkedReferences == references,
            "checking for updates does not change package references")
        try await capture(model, controller, build, name: "dependency-editor-update-available")
        await controller.findPackageVersions(for: installed, selecting: "3.0.0")
        try require(controller.catalogError != nil && controller.packageVersion.isEmpty && controller.packageBuilds == nil &&
                    controller.packageUpdates[installed.id] == nil && !controller.canInstallRegistryPackage,
            "a withdrawn update cannot fall back to a different release or retain an installable selection")
        await controller.checkPackageUpdate(installed)
        controller.packageScope = "local"
        await controller.preparePackageUpdate(installed)
        try require(controller.catalogError == nil && controller.packageName == installed.name && controller.packageVersion == "1.1.0" &&
                    controller.packageScope == "shared" && controller.registryVariant == "source",
            "update opens the newer release in the installer and preserves the installed package's storage scope")
        controller.registryInstallValues["fixture-directory"] = build.path
        await controller.installRegistryPackage()
        try require(controller.error == nil && controller.inventory.packages.contains(where: { $0.version == "1.1.0" && !$0.isMissing }),
            controller.error ?? "install the version offered by the row update action")
        let updatedReferences = try String(contentsOf: book.appendingPathComponent("packages/dependencies.index"), encoding: .utf8)
        try require(updatedReferences == "test/editor-probe\t1.1.0\n", "the book records the installed update as its required version")
        let latest = controller.inventory.packages.first { $0.version == "1.1.0" }!
        await controller.checkPackageUpdate(latest)
        try require(controller.packageUpdates[latest.id] == .current, "latest installed version is up to date despite a preview and a withdrawn release")
        try await capture(model, controller, build, name: "dependency-editor-up-to-date")
        for package in controller.inventory.packages { await controller.removePackage(package) }
        try require(controller.error == nil && controller.inventory.packages.isEmpty,
            controller.error ?? "remove registry installation; remaining packages: \(controller.inventory.packages.map(\.id))")
        try require(controller.packageUpdates.isEmpty, "removing packages invalidates their update results")
        let unavailable = try JSONDecoder().decode(NotebookInstalledPackage.self,
            from: Data(#"{"name":"unavailable","version":"1.0.0"}"#.utf8))
        controller.inventory.packages = [unavailable]
        await controller.checkPackageUpdate(unavailable)
        guard case .failed(let updateError) = controller.packageUpdates[unavailable.id] else {
            throw Failure(message: "registry outages must appear in the package row")
        }
        try require(updateError.contains("HTTP 503 UNAVAILABLE") && !controller.catalogBusy, "failed row checks expose the service error and allow retry")
        await controller.checkPackageUpdate(unavailable)
        try require(controller.packageUpdates[unavailable.id] == .failed(updateError), "failed row check can be retried")
        let slow = try JSONDecoder().decode(NotebookInstalledPackage.self,
            from: Data(#"{"name":"slow","version":"1.0.0"}"#.utf8))
        controller.inventory.packages = [slow]
        let checking = Task { await controller.checkPackageUpdate(slow) }
        try await Task.sleep(nanoseconds: 80_000_000)
        try require(controller.packageUpdates[slow.id] == .checking && controller.catalogBusy, "row exposes its in-progress check")
        controller.inventory.packages = []
        await checking.value
        try require(controller.packageUpdates.isEmpty && !controller.catalogBusy, "a removed package cannot receive a stale update result")
        controller.chooseLocalPackage("")
        controller.packageName = "missing"
        try require(controller.packageCatalog == nil && controller.packageBuilds == nil && !controller.canInstallRegistryPackage, "changing name invalidates catalog")
        await controller.findPackageVersions()
        try require(controller.catalogError == "Package 'missing' was not found in the registry." && controller.packageCatalog == nil,
            "display the missing package message instead of an internal APIError: \(controller.catalogError ?? "no error")")
        try require(controller.packageBuilds == nil && controller.packageVersion.isEmpty && !controller.catalogBusy && !controller.canInstallRegistryPackage,
            "failed lookup leaves no installable selection and releases the search button")
        controller.packageName = "unavailable"
        await controller.findPackageVersions()
        try require(controller.catalogError?.contains("HTTP 503 UNAVAILABLE") == true,
            "preserve registry service failures instead of reporting a missing package: \(controller.catalogError ?? "no error")")
        controller.packageName = "empty"
        await controller.findPackageVersions()
        try require(controller.catalogError != nil && controller.packageVersion.isEmpty, "handle an empty release index")
        controller.packageName = "slow"
        let pending = Task { await controller.findPackageVersions() }
        try await Task.sleep(nanoseconds: 80_000_000)
        controller.packageName = "editor-probe"
        await pending.value
        try require(controller.packageCatalog == nil && controller.packageBuilds == nil && !controller.catalogBusy, "ignore replies for a package name changed during lookup")
    }
    @MainActor static func main() async {
        let app = NSApplication.shared; app.setActivationPolicy(.prohibited)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("notebook-dependencies-\(UUID().uuidString)")
        let book = root.appendingPathComponent("test.sputnikbook")
        let build = URL(fileURLWithPath: CommandLine.arguments[1]).deletingLastPathComponent()
        let model = NotebookModel(workerExecutable: build.appendingPathComponent("sputnik-notebook-worker").path,
            remoteExecutable: build.appendingPathComponent("notebook-macos/sputnik-notebook-remote").path, remoteStorage: root.appendingPathComponent("settings"))
        do {
            try testUpdateVersions()
            try require(NotebookDependencyProgress(log: "\n", fallback: "Starting…").detail == "Starting…", "blank log has a visible starting state")
            let progress = NotebookDependencyProgress(log: "old output\nDownloading test/pkg@1.0.0   42% (16 MiB)\n", fallback: "")
            try require(progress.fraction == 0.42, "parse the current download percentage")
            try require(NotebookDependencyProgress(log: "Downloading test/pkg@1.0.0  100% (16 MiB)\nPreparing test/pkg@1.0.0…\n", fallback: "").fraction == nil,
                        "verification and builds do not keep a completed download bar")
            try require(NotebookDependencyProgress(log: "Downloading test/pkg@1.0.0  101% (16 MiB)", fallback: "").fraction == nil,
                        "reject invalid download percentages")
            try FileManager.default.createDirectory(at: book, withIntermediateDirectories: true)
            let document: [String: Any] = ["format": "sputnik-notebook", "version": 2, "title": "Dependency Editor", "active_sheet": "main",
                "modules": [["id": "helpers", "path": "helpers.s"]], "auto_imports": [], "inputs": [],
                "sheets": [["id": "main", "title": "Main", "cells": [["id": "1", "kind": "code", "source": "42\n", "mode": "manual"]]],
                           ["id": "other", "title": "Other", "cells": [["id": "2", "kind": "code", "source": "21 * 2\n", "mode": "manual"]]]],
                "boards": [["id": "dashboard", "title": "Dashboard", "sheet": "other", "columns": 1, "components": []]]]
            try JSONSerialization.data(withJSONObject: document).write(to: book.appendingPathComponent("project.json"))
            try Data("42\n".utf8).write(to: book.appendingPathComponent("helpers.s"))
            var files = try NotebookDependencyFiles(directory: book)
            try files.save(["requirements.txt": "numpy==2.3.0\n"])
            try require(files.text("requirements.txt") == "numpy==2.3.0\n", "save dependency declaration")
            try Data("external change\n".utf8).write(to: book.appendingPathComponent("requirements.txt"))
            var conflict = false
            do { try files.save(["requirements.txt": "overwrite\n"]) } catch { conflict = true }
            try require(conflict, "external changes must reject a stale editor")
            let outside = root.appendingPathComponent("outside")
            try Data("keep".utf8).write(to: outside)
            try FileManager.default.createSymbolicLink(at: book.appendingPathComponent("Gemfile"), withDestinationURL: outside)
            var rejected = false
            do { _ = try NotebookDependencyFiles(directory: book) } catch { rejected = true }
            try require(rejected, "dependency editor must reject symlinked inputs")
            try FileManager.default.removeItem(at: book.appendingPathComponent("Gemfile"))
            try FileManager.default.removeItem(at: book.appendingPathComponent("requirements.txt"))
            let opened = await withCheckedContinuation { c in model.open(url: book) { c.resume(returning: $0) } }
            try require(opened, model.error ?? "open fixture")
            if ProcessInfo.processInfo.environment["SPUTNIK_TEST_GRANT_RECOVERY"] == "1" {
                try await testGrantRecovery(book: book, build: build, root: root)
                await withCheckedContinuation { c in model.shutdown { c.resume() } }
                try FileManager.default.removeItem(at: root)
                print("notebook grant recovery tests passed")
                return
            }
            try await testGrantRecovery(book: book, build: build, root: root)
            try await testWorkerSheetSelection(model)
            try await testGrantScopes(book: book, build: build, root: root)
            try await testPermissionHandoff(book: book, build: build, root: root)
            if ProcessInfo.processInfo.environment["SPUTNIK_TEST_PERMISSION_HANDOFF"] == "1" {
                try await testRemoteAutomaticPermissionStorage(model)
                await withCheckedContinuation { c in model.shutdown { c.resume() } }
                try FileManager.default.removeItem(at: root)
                print("notebook permission handoff tests passed")
                return
            }
            let controller = NotebookDependencyController(model: model)
            try require(controller.packageScope == "shared", "shared package storage is the default")
            await controller.load()
            try require(controller.error == nil, controller.error ?? "load dependency editor")
            if ProcessInfo.processInfo.environment["SPUTNIK_TEST_PACKAGE_CATALOG"] == "1" {
                try await testCatalog(controller, model: model, build: build)
                await withCheckedContinuation { c in model.shutdown { c.resume() } }
                try FileManager.default.removeItem(at: root)
                print("notebook package catalog tests passed")
                return
            }
            controller.python = ProcessInfo.processInfo.environment["SPUTNIK_TEST_PYTHON"] ?? "/opt/homebrew/bin/python3.14"
            controller.requirements = "\n"
            await controller.prepare()
            try require(controller.error == nil, controller.error ?? "prepare local venv")
            try require(controller.inventory.environments.last?.state == "ready", "environment must become ready")
            let settings = try await model.workerSettings(for: model.activeTab!)
            try require(settings.environment_directory?.contains("/environments/") == true, "all local workers select the prepared environment")
            try require(!model.dependencyOperationActive && !controller.busy, "dependency operation releases UI ownership")
            let source = root.appendingPathComponent("package-source")
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: false)
            try Data("name: editor-probe\nversion: \"1.0.0\"\nfiles: [probe.s]\nmodule_names: {probe.s: editor_probe}\n".utf8).write(to: source.appendingPathComponent("sputnik.build.yaml"))
            try Data("package editor_probe\nexport answer\ndef answer(): 42\n".utf8).write(to: source.appendingPathComponent("probe.s"))
            controller.packageSource = source.path
            await controller.installPackage()
            try require(controller.error == nil, controller.error ?? "install local package through editor")
            try require(controller.inventory.packages.first?.name == "editor-probe", "show installed notebook package")
            try require(controller.inventory.packages.first?.scope == "shared", "show a shared package reference")
            controller.packageScope = "local"
            await controller.installPackage()
            try require(controller.error == nil && controller.inventory.packages.first?.scope == "local", controller.error ?? "replace the shared reference with a notebook-only package")
            controller.packageScope = "shared"
            for ecosystem in ["Sputnik", "Python", "Ruby"] {
                try await capture(model, controller, build, ecosystem: ecosystem, name: "dependency-editor-" + ecosystem.lowercased())
            }
            await controller.removePackage(controller.inventory.packages.first!)
            try require(controller.error == nil && controller.inventory.packages.isEmpty, controller.error ?? "remove local package through editor")
            // Exercise native opt-in, explicit variants and removal through
            // the real editor -> dependency helper -> SDK installer path.
            let workspace = build.deletingLastPathComponent().deletingLastPathComponent()
            let sdk = workspace.appendingPathComponent("sputnik-lang/build/sputnik")
            func command(_ executable: URL, _ arguments: [String]) throws {
                let process = Process(); let output = Pipe()
                process.executableURL = executable; process.arguments = arguments
                process.standardOutput = output; process.standardError = output
                try process.run()
                let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                process.waitUntilExit()
                try require(process.terminationStatus == 0, text)
            }
            let native = root.appendingPathComponent("native-source")
            try FileManager.default.createDirectory(at: native, withIntermediateDirectories: false)
            try Data("#include \"runtime/sputnik_ext.h\"\nextern \"C\" const char *sputnik_language_version(){return SPUTNIK_VERSION;}\nextern \"C\" SputnikStatus editor_answer(SputnikCtx*c,const SputnikValue*,size_t,SputnikValue*out){*out=sputnik_make_int(c,42);return SPUTNIK_OK;}\n".utf8).write(to: native.appendingPathComponent("answer.cpp"))
            try Data("package editor_native\nexport answer\nnative def answer() -> Int from \"editor_answer\"\n".utf8).write(to: native.appendingPathComponent("main.s"))
            try command(URL(fileURLWithPath: "/usr/bin/clang++"), ["-std=c++17", "-O2", "-mmacosx-version-min=14.0", "-dynamiclib", "-Wl,-undefined,dynamic_lookup", "-I" + workspace.appendingPathComponent("sputnik-lang").path, native.appendingPathComponent("answer.cpp").path, "-o", native.appendingPathComponent("answer.dylib").path])
            #if arch(arm64)
            let arch = "aarch64"
            #else
            let arch = "x86_64"
            #endif
            for variant in ["cpu-a", "cpu-b"] {
                let bundle = variant == "cpu-b" ? "runtime" : "none"
                let manifest = "name: editor-native\nversion: \"1.0.0\"\nfiles: [main.s, answer.dylib]\nmodule_names: {main.s: editor_native}\nprofiles: {required: [core.v1, ffi.v1]}\nartifact: {variant: \"\(variant)\", bundle: \"\(bundle)\"}\ntarget: {os: macos, arch: \"\(arch)\", min_os: \"14.0\", compute_backend: cpu}\nnative_extensions: [{name: answer, kind: prebuilt, library: answer.dylib, sputnik_version: \"1.0.0\"}]\n"
                try Data(manifest.utf8).write(to: native.appendingPathComponent("sputnik.build.yaml"))
                try command(sdk, ["pkg", "build", native.path, "--out", root.appendingPathComponent(variant + ".sputnikpkg").path])
            }
            controller.packageSource = root.appendingPathComponent("cpu-a.sputnikpkg").path
            await controller.installPackage()
            try require(controller.error != nil && controller.inventory.packages.isEmpty, "native archive needs explicit opt-in")
            controller.packageAllowNative = true
            controller.packageVariant = "wrong-variant"
            await controller.installPackage()
            try require(controller.error != nil && controller.inventory.packages.isEmpty, "explicit variant must reach the installer")
            for variant in ["cpu-a", "cpu-b"] {
                controller.chooseLocalPackage(root.appendingPathComponent(variant + ".sputnikpkg").path)
                await controller.installPackage()
                try require(controller.error == nil, controller.error ?? "install native variant through editor")
            }
            try require(Set(controller.inventory.packages.map(\.id)).count == 2, "variants of one release need separate rows")
            try require(Set(controller.inventory.packages.compactMap(\.variant)) == ["cpu-a", "cpu-b"], "inventory retains exact variant")
            try require(controller.inventory.packages.allSatisfy { $0.digest?.hasPrefix("sha256:") == true }, "inventory retains archive hashes")
            await controller.removePackage(controller.inventory.packages.first { $0.variant == "cpu-a" }!)
            try require(controller.error == nil && controller.inventory.packages.count == 1 && controller.inventory.packages.first?.variant == "cpu-b", "removal keeps the other installed variant")
            await controller.removePackage(controller.inventory.packages.first!)
            try require(controller.error == nil && controller.inventory.packages.isEmpty, "remove remaining native variant")
            controller.packageVariant = ""
            controller.ruby = ProcessInfo.processInfo.environment["SPUTNIK_TEST_RUBY"] ?? "ruby"
            controller.gemfile = "source \"https://rubygems.org\"\n"
            await controller.resolveRuby()
            try require(controller.error == nil, controller.error ?? "resolve Ruby lock through editor")
            try require(FileManager.default.fileExists(atPath: book.appendingPathComponent("Gemfile.lock").path), "save resolved lock in notebook")
            await controller.prepare()
            try require(controller.error == nil, controller.error ?? "prepare both Python and Ruby through editor")
            let pycall = build.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("pycall")
            if FileManager.default.fileExists(atPath: pycall.appendingPathComponent("sputnik.build.yaml").path) {
                controller.packageSource = pycall.path
                await controller.installPackage()
                try require(controller.error == nil, controller.error ?? "install native bridge through editor")
                let tab = model.activeTab!
                let settings = try await model.workerSettings(for: tab)
                try await model.configureWorker(tab, text: "ffi.call\nffi.load", settings: settings)
                model.editSource("import pycall.sys as sys\nsys.prefix\n", cell: tab.cells[0], tab: tab)
                let ran = await withCheckedContinuation { c in model.perform("run", tab: tab, cell: tab.cells[0]) { c.resume(returning: $0) } }
                try require(ran && model.activeTab!.cells[0].ok && model.activeTab!.cells[0].result.contains("/.venv"),
                    "native notebook import uses the selected venv and explicit worker grants: \(model.error ?? model.activeTab!.cells[0].error)")
                await controller.removePackage(controller.inventory.packages.first!)
                try require(controller.error == nil && controller.inventory.packages.isEmpty, controller.error ?? "remove loaded native bridge")
            }
            await withCheckedContinuation { c in model.shutdown { c.resume() } }
            try FileManager.default.removeItem(at: root)
            print("notebook dependency editor tests passed")
        } catch {
            await withCheckedContinuation { c in model.shutdown { c.resume() } }
            fputs("dependency editor tests failed: \(error)\nFixture: \(root.path)\n", stderr); exit(1)
        }
    }
}

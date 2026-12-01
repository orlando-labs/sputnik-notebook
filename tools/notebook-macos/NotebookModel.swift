import AppKit
import Combine
import Foundation

func notebookEnvironmentMessage(_ message: String) -> String {
    let prefix = "missing bundled module dependency: "
    guard let range = message.range(of: prefix) else { return message }
    let module = message[range.upperBound...].prefix { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." }
    guard !module.isEmpty else { return "A package module is unavailable. Open Dependencies to check the installed packages." }
    return "Package module '\(module)' is unavailable in this notebook. Open Dependencies to install its package or check its short import name."
}

struct NotebookOutput: Decodable {
    let stream: String; let text: String
    var source_file: String? = nil
    var source_line: Int? = nil
    var displayText: String { Self.displayText(text) }
    static func displayText(_ text: String) -> String {
        guard let last = text.last, last == "\n" || last == "\r" || last == "\r\n" else { return text }
        return String(text.dropLast())
    }
}
struct NotebookOutputSource {
    let tab: NotebookTab, cell: NotebookCell
    let source: String, label: String
    let range: NotebookSourceRange
}
struct NotebookLocal: Decodable {
    let name: String, value: String, role: String, binding_kind: String
    let initialized: Bool, watched: Bool
    // Older bridge snapshots do not have a text representation yet. Keep
    // decoding those snapshots and use the debug value only as a fallback.
    let text_value: String?

    init(name: String, value: String, role: String, binding_kind: String,
         initialized: Bool, watched: Bool, text_value: String? = nil) {
        self.name = name
        self.value = value
        self.role = role
        self.binding_kind = binding_kind
        self.initialized = initialized
        self.watched = watched
        self.text_value = text_value
    }

    private enum CodingKeys: String, CodingKey {
        case name, value, role, binding_kind, initialized, watched, text_value
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        name = try values.decode(String.self, forKey: .name)
        value = try values.decode(String.self, forKey: .value)
        role = try values.decode(String.self, forKey: .role)
        binding_kind = try values.decode(String.self, forKey: .binding_kind)
        initialized = try values.decode(Bool.self, forKey: .initialized)
        watched = try values.decode(Bool.self, forKey: .watched)
        text_value = try values.decodeIfPresent(String.self, forKey: .text_value)
    }
}
struct NotebookCellExport: Codable, Sendable {
    let name: String
    let binding: String
}
struct NotebookSheetImport: Codable, Identifiable, Hashable {
    var name: String
    let sheet: String
    let cell: String
    let `export`: String
    var id: String { name }
}
struct NotebookCell: Decodable, Identifiable {
    var previous_run: Bool? = nil
    var previous_source_matches: Bool? = nil
    var exports: [NotebookCellExport]? = nil
    var error_ranges: [NotebookSourceRange]? = nil
    var diagnostics: [NotebookSourceDiagnostic]? = nil
    var cell_ui: NotebookCellUI? = nil
    var cell_inputs: [NotebookProjectInput]? = nil
    var canCollapseSource: Bool { kind == "code" && cell_ui?.post.isEmpty == false }
    var elapsed_ms: UInt64? = nil
    var environment_rebuild_ms: UInt64? = nil
    var stopwatches: [NotebookStopwatch]? = nil
    var result_format: NotebookResultFormat? = nil
    var displays: [NotebookFigurePanel]? = nil
    var progress: [NotebookProgress]? = nil
    var charts: [NotebookLiveChart]? = nil
    var images: [NotebookImageSeries]? = nil
    var audio: [NotebookAudioStream]? = nil
    var audio_controls: [NotebookAudioControl]? = nil
    let id: String, kind: String, source: String, formatting: String
    let watch: Bool, dirty: Bool, ok: Bool
    let result: String
    var error: String
    let output: [NotebookOutput], locals: [NotebookLocal]
}
struct NotebookResultFormat: Decodable {
    let pretty: String
    let is_container: Bool, truncated: Bool, pretty_truncated: Bool
    var table_json: String? = nil
}
struct NotebookCellPresentation {
    let cell: NotebookCell
    let stale: Bool, running: Bool
    let result: NotebookCellResult?
    let progress: [NotebookProgress]
    let figures: [NotebookFigurePanel]
    var hasResult: Bool { result != nil }
}
struct NotebookCellResult {
    let text: String
    let format: NotebookResultFormat?
    var previous = false
}
struct NotebookProgress: Decodable, Identifiable {
    let id: String, description: String
    let current: Double, total: Double
    let elapsed_ms: UInt64
    let done: Bool
}
struct NotebookStopwatch: Decodable, Identifiable {
    let id: String
    var elapsed_ms: UInt64
    let done: Bool
}
struct NotebookElapsed {
    let milliseconds: UInt64
    let running: Bool
    var environmentRebuildMilliseconds: UInt64? = nil
    var help: String {
        let execution = "Cell execution: \(milliseconds) ms" + (running ? " · running" : "")
        guard let preparation = environmentRebuildMilliseconds else { return execution }
        return "Environment rebuilt before this run.\nPreparation: \(preparation) ms\n\(execution)\nPreparation is excluded from the cell execution time."
    }
}
struct NotebookChartPoint: Decodable, Equatable {
    let x: Double, y: Double
}
struct NotebookLiveChart: Decodable, Identifiable, Equatable {
    let id: String
    var points: [NotebookChartPoint]
    var total_points: UInt64
    var replace_chart: Bool

    func sampledPoints(maxCount: Int) -> [NotebookChartPoint] {
        guard points.count > maxCount, maxCount >= 4 else { return points }
        // Preserve extrema in each bucket so narrow loss charts retain spikes.
        let buckets = (maxCount - 2) / 2
        var sampled = [points[0]]
        for bucket in 0..<buckets {
            let start = 1 + bucket * (points.count - 2) / buckets
            let end = 1 + (bucket + 1) * (points.count - 2) / buckets
            var minimum = start, maximum = start
            for index in start..<end {
                if points[index].y < points[minimum].y { minimum = index }
                if points[index].y > points[maximum].y { maximum = index }
            }
            sampled.append(points[min(minimum, maximum)])
            if minimum != maximum { sampled.append(points[max(minimum, maximum)]) }
        }
        sampled.append(points[points.count - 1])
        return sampled
    }
}
struct NotebookImageSeries: Codable, Identifiable, Equatable {
    let id: String
    let caption: String
    let images: [NotebookFigurePanel]
}
struct NotebookImageInput: Decodable {
    let sheet: String, id: String, caption: String
    var selected: Int
    let images: [NotebookFigurePanel]
}
struct NotebookLiveCell: Decodable, Identifiable {
    var elapsed_ms: UInt64? = nil
    var environment_rebuild_ms: UInt64? = nil
    var timing_running: Bool? = nil
    var stopwatches: [NotebookStopwatch]? = nil
    var stopwatches_updated: Bool? = nil
    var displays_updated: Bool? = nil
    var progress_updated: Bool? = nil
    var charts_updated: Bool? = nil
    var charts_reset: Bool? = nil
    var images_updated: Bool? = nil
    var audio_updated: Bool? = nil
    var audio_reset: Bool? = nil
    var audio_controls_updated: Bool? = nil
    var output_updated: Bool? = nil
    var output: [NotebookOutput]? = nil
    let id: String
    var displays: [NotebookFigurePanel]
    var progress: [NotebookProgress]
    var charts: [NotebookLiveChart]
    var images: [NotebookImageSeries]? = nil
    var audio: [NotebookAudioStream]? = nil
    var audio_controls: [NotebookAudioControl]? = nil
}
private struct NotebookLiveSnapshot: Decodable {
    var telemetry: NotebookRuntimeTelemetry? = nil
    var telemetry_updated: Bool? = nil
    let tab: String?
    let executing_cell: String?
    let cells: [NotebookLiveCell]
}
struct NotebookCellLocation: Equatable {
    let tab: String, cell: String
}
struct NotebookExecutionIssue {
    let title: String, message: String
    var location: NotebookCellLocation? = nil
    var source: String? = nil
    var range: NotebookSourceRange? = nil
}
struct NotebookCellNavigation: Equatable {
    let location: NotebookCellLocation
    var selection: NotebookSourceSelection? = nil
    let request = UUID()
}
struct NotebookTab: Decodable, Identifiable {
    var module_path: String? = nil
    var imports: [NotebookSheetImport]? = nil
    var cyclic_imports: Bool? = nil
    var iteration_cell: String? = nil
    var module_errors: [NotebookModuleError]? = nil
    var telemetry: NotebookRuntimeTelemetry? = nil
    let id: String, kind: String, title: String
    let modified: Bool, environment_stale: Bool, auto_import: Bool
    let status: String
    var environment_error: String
    let environment_output: [NotebookOutput]
    let selected_cell: String
    var cells: [NotebookCell]

    /// Positions include text cells and change when the sheet is reordered.
    /// Saved component bindings always retain the stable cell ID instead.
    func cellNumber(for cellID: String) -> String? {
        cells.firstIndex(where: { $0.id == cellID }).map { String(format: "%02d", $0 + 1) }
    }
    func cellLabel(for cellID: String) -> String {
        cellNumber(for: cellID).map { "Cell \($0)" } ?? "Source cell unavailable"
    }
}
struct NotebookDependency: Decodable, Identifiable {
    let path: String
    let auto_import: Bool
    var native: Bool? = nil
    var id: String { path }
}
struct NotebookSnapshot: Decodable {
    var bookmarks: [NotebookCodeBookmark]? = nil
    var saved_bookmarks: [NotebookCodeBookmark]? = nil
    var resource_policy: NotebookResourcePolicy? = nil
    var retain_cell_results: Bool? = nil
    var image_inputs: [NotebookImageInput]? = nil
    var accepted_data: [NotebookAcceptedData]? = nil
    var audio_inputs: [NotebookAudioInput]? = nil
    var dependencies: [NotebookDependency]? = nil
    var inputs: [NotebookProjectInput]? = nil
    var boards: [NotebookBoard]? = nil
    var periodic_results: [NotebookPeriodicResult]? = nil
    let title: String, path: String, selected_tab: String
    let modified_count: Int, environment_generation: Int
    var tabs: [NotebookTab]
}

private struct SourceKey: Hashable { let tab: String; let cell: String }
private struct ImageSelectionKey: Hashable { let tab: String; let channel: String }
private struct PendingImageSelection { let index: Int; let request = UUID() }
private struct SourceDraft {
    let source: String
    // nil identifies executable source; empty string is an unformatted text block.
    let formatting: String?
}
private struct SourceEdit { let key: SourceKey; let draft: SourceDraft }

enum NotebookOpeningStage: String, CaseIterable {
    case reading, restoring, decoding, preparing, presenting
    var title: String {
        switch self {
        case .reading: return "Reading notebook files…"
        case .restoring: return "Restoring saved results…"
        case .decoding: return "Loading images and results…"
        case .preparing: return "Preparing workspace…"
        case .presenting: return "Opening workspace…"
        }
    }
    var detail: String {
        switch self {
        case .reading: return "Loading sheets, modules and saved images."
        case .restoring, .decoding: return "Large notebooks with many images can take a little longer."
        case .preparing, .presenting: return "Preparing sheets and boards for display."
        }
    }
}
struct NotebookOpeningState: Identifiable {
    let id: UUID
    let name: String
    let creating: Bool
    let started: Date
    var stage: NotebookOpeningStage = .reading
}
struct NotebookOpenMetrics: Codable {
    var milliseconds: [String: Double] = [:]
    var snapshotBytes = 0
    var totalMilliseconds: Double { milliseconds.values.reduce(0, +) }
}

/// Live presentations have a different lifetime and update rate from the
/// document. Only mounted consumers of this sheet/cell subscribe to this signal.
final class NotebookLiveUpdates: ObservableObject {
    let objectWillChange = ObservableObjectPublisher()
    private(set) var revision: UInt64 = 0
    func publish() {
        revision &+= 1
        objectWillChange.send()
    }
}
enum NotebookLiveUpdateKind: Hashable { case presentation, charts, images, runtime }
private struct LiveUpdateKey: Hashable {
    let tab: String
    let cell: String?
    let kind: NotebookLiveUpdateKind
}
struct NotebookFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

func normalizedWorkerGrants(_ text: String) throws -> String {
    guard !text.utf8.contains(0) else { throw NotebookFailure(message: "Worker grants cannot contain NUL characters.") }
    var error: UnsafeMutablePointer<CChar>?
    guard let result = sputnik_notebook_normalize_grants(text, &error) else {
        defer { sputnik_notebook_string_free(error) }
        throw NotebookFailure(message: error.map { String(cString: $0) } ?? "Invalid worker grants.")
    }
    defer { sputnik_notebook_string_free(result) }
    return String(cString: result)
}

func workerGrantCatalog() -> [String] {
    guard let value = sputnik_notebook_grant_catalog() else { return [] }
    defer { sputnik_notebook_string_free(value) }
    return String(cString: value).split(separator: "\n").map(String.init)
}

func missingWorkerGrants(_ required: [String], from existing: [String]) throws -> [String] {
    guard !(required + existing).contains(where: { $0.utf8.contains { $0 < 32 || $0 == 127 } }) else {
        throw NotebookFailure(message: "Worker grants cannot contain control characters.")
    }
    var error: UnsafeMutablePointer<CChar>?
    guard let value = sputnik_notebook_missing_grants(existing.joined(separator: "\n"), required.joined(separator: "\n"), &error) else {
        defer { sputnik_notebook_string_free(error) }
        throw NotebookFailure(message: error.map { String(cString: $0) } ?? "Invalid package grants.")
    }
    defer { sputnik_notebook_string_free(value) }
    return String(cString: value).split(separator: "\n").map(String.init)
}

/// Recover only explicit capability requests, keeping their original targets.
/// Ordinary filesystem and package errors must not suggest broader permissions.
func notebookRequiredGrants(for message: String) -> [String] {
    var required: [String] = []
    if message.contains("Native dependencies require explicit trust before Run.") {
        required += ["ffi.call=*", "ffi.load=*"]
    }
    let patterns = [
        #"(?:capability is not granted:|capability denied:|capability grant is missing for)\h*([^\r\n]+)"#,
        #"requires --grant ([^\s]+)"#
    ]
    for pattern in patterns {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { continue }
        for match in expression.matches(in: message, range: NSRange(message.startIndex..., in: message)) {
            guard let range = Range(match.range(at: 1), in: message),
                  let normalized = try? normalizedWorkerGrants(String(message[range]).trimmingCharacters(in: .whitespaces)),
                  !normalized.isEmpty else { continue }
            required += normalized.split(separator: "\n").map(String.init)
        }
    }
    return Set(required).sorted()
}
private final class NotebookControl {
    let pointer: OpaquePointer
    init(_ pointer: OpaquePointer) { self.pointer = pointer }
    deinit { sputnik_notebook_control_destroy(pointer) }
}

// The C++ host and all its Sessions have exactly one serial owner. Only
// immutable, decoded snapshots cross to AppKit's main thread; no runtime
// values, callbacks or borrowed Session pointers do.
private final class NotebookWorker {
    let executable: String?
    // Main-thread access only. Independent C++ lifetime, not a borrowed host.
    private var control: NotebookControl?
    var isolated: Bool { control != nil }
    private let settingsURL: URL
    private var settingsPath = ""
    private var localGrants: [String: String] = [:]
    init(executable: String?, settingsURL: URL) { self.executable = executable; self.settingsURL = settingsURL }
    func grants(tab: String, completion: @escaping (String) -> Void) {
        queue.async { let text = self.localGrants[tab] ?? ""; DispatchQueue.main.async { completion(text) } }
    }
    private func storedGrants() throws -> [String: [String: String]] {
        guard FileManager.default.fileExists(atPath: settingsURL.path) else { return [:] }
        return try JSONDecoder().decode([String: [String: String]].self, from: Data(contentsOf: settingsURL))
    }
    var phase: Int { Int(sputnik_notebook_control_phase(control?.pointer)) }
    func stop(force: Bool) -> Bool { sputnik_notebook_control_stop(control?.pointer, force ? 1 : 0) != 0 }
    func prepareExecution() { sputnik_notebook_control_prepare(control?.pointer) }
    func finishExecution() { sputnik_notebook_control_finish(control?.pointer) }
    private let liveQueue = DispatchQueue(label: "org.sputniklang.notebook.live", qos: .utility)
    func takeLive(_ completion: @escaping (NotebookLiveSnapshot?) -> Void) {
        let currentControl = control
        liveQueue.async {
            var snapshot: NotebookLiveSnapshot?
            if let json = sputnik_notebook_control_live(currentControl?.pointer) {
                snapshot = try? JSONDecoder().decode(NotebookLiveSnapshot.self, from: Data(bytes: json, count: strlen(json)))
                sputnik_notebook_string_free(json)
            }
            DispatchQueue.main.async { completion(snapshot) }
        }
    }
    let queue = DispatchQueue(label: "org.sputniklang.notebook.runtime", qos: .userInitiated)
    private var handle: OpaquePointer?
    // Serial-owner identity: reject stale work before touching the current handle.
    private var document: UUID?
    private var paused = false
    private var external = false

    private func failure(_ error: UnsafeMutablePointer<CChar>?) -> NotebookFailure {
        defer { sputnik_notebook_string_free(error) }
        return NotebookFailure(message: error.map { String(cString: $0) } ?? "Notebook operation failed.")
    }

    private func snapshot(willDecode: ((Int) -> Void)? = nil) throws -> NotebookSnapshot {
        var error: UnsafeMutablePointer<CChar>?
        guard let json = sputnik_notebook_snapshot(handle, &error) else { throw failure(error) }
        defer { sputnik_notebook_string_free(json) }
        let count = strlen(json)
        willDecode?(count)
        let state = try JSONDecoder().decode(NotebookSnapshot.self, from: Data(bytes: json, count: count))
        if let message = state.resource_policy?.validationError { throw NotebookFailure(message: message) }
        return state
    }

    private func command(_ action: String, tab: String = "", cell: String = "", text: String = "") throws {
        guard ![action, tab, cell, text].contains(where: { $0.utf8.contains(0) }) else {
            throw NotebookFailure(message: "This editor cannot submit embedded NUL characters. The original file has not been overwritten.")
        }
        var error: UnsafeMutablePointer<CChar>?
        let result = cell.withCString { cellPointer in
            sputnik_notebook_command(handle, action, tab, cell.isEmpty ? nil : cellPointer, text, &error)
        }
        guard result != 0 else { throw failure(error) }
    }

    // Destruction runs on the same serial owner as all host commands.
    private func retireHost(completion: (() -> Void)? = nil) {
        sputnik_notebook_destroy(handle)
        handle = nil
        completion?()
    }

    func open(path: String, create: Bool, title: String, document: UUID,
              progress: @escaping (NotebookOpeningStage) -> Void,
              completion: @escaping (NotebookSnapshot?, String?, NotebookOpenMetrics) -> Void) {
        queue.async {
            var candidate: OpaquePointer?
            var metrics = NotebookOpenMetrics()
            var stage = NotebookOpeningStage.reading
            var stageStarted = ProcessInfo.processInfo.systemUptime
            func advance(_ next: NotebookOpeningStage) {
                let now = ProcessInfo.processInfo.systemUptime
                metrics.milliseconds[stage.rawValue] = (now - stageStarted) * 1000
                stage = next; stageStarted = now
                DispatchQueue.main.async { progress(next) }
            }
            func finishedMetrics() -> NotebookOpenMetrics {
                metrics.milliseconds[stage.rawValue] = (ProcessInfo.processInfo.systemUptime - stageStarted) * 1000
                return metrics
            }
            do {
                guard !path.utf8.contains(0), !title.utf8.contains(0) else {
                    throw NotebookFailure(message: "Project paths and titles cannot contain NUL characters.")
                }
                var error: UnsafeMutablePointer<CChar>?
                candidate = sputnik_notebook_open(path, create ? 1 : 0, title, &error)
                guard candidate != nil else { throw self.failure(error) }
                advance(.restoring)
                // Decode before replacing the current project, including on
                // malformed/unsupported source bytes or protocol failures.
                let previous = self.handle
                self.handle = candidate
                let initial: NotebookSnapshot
                do {
                    initial = try self.snapshot { bytes in
                        metrics.snapshotBytes = bytes
                        advance(.decoding)
                    }
                }
                catch { self.handle = previous; throw error }
                self.handle = previous
                advance(.preparing)
                // Every GUI execution uses the helper, including Finder opens.
                // Enabling transport is inert; only execution loads code.
                var candidateControl: NotebookControl?
                if let executable = self.executable {
                    guard let pointer = sputnik_notebook_enable_worker(candidate, executable, &error) else {
                        throw self.failure(error)
                    }
                    candidateControl = NotebookControl(pointer)
                } else { throw NotebookFailure(message: "Notebook worker executable is unavailable.") }
                let grants = try self.storedGrants()[initial.path] ?? [:]
                if let book = grants["@book"] {
                    let text = try normalizedWorkerGrants(book)
                    guard sputnik_notebook_command(candidate, "book_worker_grants", nil, nil, text, &error) != 0 else { throw self.failure(error) }
                }
                for tab in initial.tabs where grants[tab.id] != nil {
                    let text = try normalizedWorkerGrants(grants[tab.id]!)
                    guard sputnik_notebook_command(candidate, "worker_grants", tab.id, nil, text, &error) != 0 else { throw self.failure(error) }
                }
                for tab in initial.tabs where grants["@environment:" + tab.id] != nil {
                    let directory = grants["@environment:" + tab.id]!
                    guard sputnik_notebook_command(candidate, "worker_environment", tab.id, nil, directory, &error) != 0 else { throw self.failure(error) }
                }
                let workers = Set(initial.tabs.map(\.id) + ["@book"])
                let requests = grants.filter { workers.contains($0.key) }
                    .mapValues { $0.split(separator: "\n").map(String.init) }
                try? NotebookPermissionRequests.record(requests, in: URL(fileURLWithPath: initial.path))
                self.retireHost()
                self.handle = candidate
                self.document = document
                candidate = nil
                self.paused = false
                self.settingsPath = initial.path
                self.localGrants = grants
                let nextControl = candidateControl
                let report = finishedMetrics()
                DispatchQueue.main.async { self.control = nextControl; completion(initial, nil, report) }
            } catch {
                sputnik_notebook_destroy(candidate)
                let message = error.localizedDescription
                let report = finishedMetrics()
                DispatchQueue.main.async { completion(nil, message, report) }
            }
        }
    }

    func execute(edits: [SourceEdit], document: UUID, action: String, tab: String, cell: String, text: String,
                 bookmarks: String? = nil,
                 trustNative: Bool = false,
                 completion: @escaping (NotebookSnapshot?, String?) -> Void) {
        queue.async {
            guard self.document == document else {
                DispatchQueue.main.async { completion(nil, "Notebook document was replaced.") }; return
            }
            var operationError: String?
            do {
                if let bookmarks { try self.command("bookmarks", text: bookmarks) }
                if trustNative { try self.command("trust_native", tab: tab) }
                for edit in edits {
                    if let formatting = edit.draft.formatting {
                        var content: [String: Any] = ["source": edit.draft.source]
                        if !formatting.isEmpty {
                            content["formatting"] = try JSONSerialization.jsonObject(with: Data(formatting.utf8))
                        }
                        let payload = try JSONSerialization.data(withJSONObject: content, options: [.sortedKeys])
                        try self.command("rich_source", tab: edit.key.tab, cell: edit.key.cell,
                                         text: String(decoding: payload, as: UTF8.self))
                    } else {
                        try self.command("source", tab: edit.key.tab, cell: edit.key.cell, text: edit.draft.source)
                    }
                }
                try self.command(action, tab: tab, cell: cell, text: text)
                if action == "worker_grants" || action == "book_worker_grants" || action == "worker_environment" {
                    let normalized = action == "worker_environment" ? text : try normalizedWorkerGrants(text)
                    let settingKey = action == "book_worker_grants" ? "@book" : (action == "worker_grants" ? tab : "@environment:" + tab)
                    self.localGrants[settingKey] = normalized
                    var saved = try self.storedGrants()
                    saved[self.settingsPath, default: [:]][settingKey] = normalized
                    do { try NotebookRemoteController.write(try JSONEncoder().encode(saved), to: self.settingsURL) }
                    catch { throw NotebookFailure(message: "Worker grants applied, but could not save settings: \(error.localizedDescription)") }
                    if action != "worker_environment" {
                        do {
                            try NotebookPermissionRequests.record(normalized.split(separator: "\n").map(String.init),
                                worker: settingKey, in: URL(fileURLWithPath: self.settingsPath))
                        } catch { throw NotebookFailure(message: "Worker grants applied, but could not save handoff requests: \(error.localizedDescription)") }
                    }
                }
            } catch { operationError = error.localizedDescription }
            var state: NotebookSnapshot?
            do { state = try self.snapshot() }
            catch { if operationError == nil { operationError = error.localizedDescription } }
            let result = state, message = operationError
            DispatchQueue.main.async { completion(result, message) }
        }
    }

    // Selection changes no source or presentation. In particular, never turn a
    // sidebar click into serialization/decoding of every result in the book.
    func select(tab: String, document: UUID, completion: @escaping (String?) -> Void) {
        queue.async {
            guard self.document == document else { return }
            var failure: String?
            do { try self.command("select", tab: tab) }
            catch { failure = error.localizedDescription }
            DispatchQueue.main.async { completion(failure) }
        }
    }
    func selectImage(_ index: Int, channel: String, tab: String, document: UUID, completion: @escaping (String?) -> Void) {
        queue.async {
            var failure: String?
            do {
                guard self.document == document else { throw NotebookFailure(message: "Notebook document was replaced.") }
                try self.command("image_select", tab: tab, cell: channel, text: String(index))
            } catch { failure = error.localizedDescription }
            let message = failure
            DispatchQueue.main.async { completion(message) }
        }
    }

    func setExternal(_ enabled: Bool, document: UUID) {
        queue.async {
            guard self.document == document else { return }
            self.external = enabled
            var error: UnsafeMutablePointer<CChar>?
            _ = sputnik_notebook_external(self.handle, enabled ? 1 : 0, &error)
            sputnik_notebook_string_free(error)
        }
    }

    func export(edits: [SourceEdit], document: UUID, bookmarks: String? = nil, completion: @escaping (NotebookRemoteExport?, NotebookSnapshot?, String?) -> Void) {
        queue.async {
            do {
                guard self.document == document else { throw CancellationError() }
                if let bookmarks { try self.command("bookmarks", text: bookmarks) }
                for edit in edits {
                    if let formatting = edit.draft.formatting {
                        var value: [String: Any] = ["source": edit.draft.source]
                        if !formatting.isEmpty { value["formatting"] = try JSONSerialization.jsonObject(with: Data(formatting.utf8)) }
                        try self.command("rich_source", tab: edit.key.tab, cell: edit.key.cell,
                                         text: String(decoding: JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self))
                    } else { try self.command("source", tab: edit.key.tab, cell: edit.key.cell, text: edit.draft.source) }
                }
                var error: UnsafeMutablePointer<CChar>?
                guard let json = sputnik_notebook_export(self.handle, &error) else { throw self.failure(error) }
                defer { sputnik_notebook_string_free(json) }
                guard let disk = sputnik_notebook_disk_export(self.handle, &error) else { throw self.failure(error) }
                defer { sputnik_notebook_string_free(disk) }
                let exported = NotebookRemoteExport(current: String(cString: json), disk: String(cString: disk)), state = try self.snapshot()
                DispatchQueue.main.async { completion(exported, state, nil) }
            } catch { let message = error.localizedDescription; DispatchQueue.main.async { completion(nil, nil, message) } }
        }
    }

    func restore(_ exported: String, document: UUID, completion: @escaping (NotebookSnapshot?, String?) -> Void) {
        queue.async {
            do {
                guard self.document == document else { throw CancellationError() }
                guard let value = try JSONSerialization.jsonObject(with: Data(exported.utf8)) as? [String: Any],
                      let document = value["document"] as? String, let modules = value["modules"] as? [String: String],
                      let parsed = try JSONSerialization.jsonObject(with: Data(document.utf8)) as? [String: Any] else {
                    throw NotebookFailure(message: "Invalid remote draft checkpoint.")
                }
                var error: UnsafeMutablePointer<CChar>?
                guard sputnik_notebook_restore_document(self.handle, document, &error) != 0 else { throw self.failure(error) }
                let initial = try self.snapshot()
                for module in parsed["modules"] as? [[String: Any]] ?? [] {
                    guard let id = module["id"] as? String, let path = module["path"] as? String,
                          let source = modules[path], let tab = initial.tabs.first(where: { $0.id == "module:" + id }), let cell = tab.cells.first else { continue }
                    try self.command("source", tab: tab.id, cell: cell.id, text: source)
                }
                let state = try self.snapshot()
                DispatchQueue.main.async { completion(state, nil) }
            } catch { let message = error.localizedDescription; DispatchQueue.main.async { completion(nil, message) } }
        }
    }

    func remoteResult(sheet: String, source: String, data: Data, stale: Bool, document: UUID,
                      completion: @escaping (NotebookSnapshot?, String?) -> Void) {
        queue.async {
            do {
                guard self.document == document else { throw CancellationError() }
                var error: UnsafeMutablePointer<CChar>?
                let ok = data.withUnsafeBytes { bytes in
                    sputnik_notebook_remote_result(self.handle, sheet, source, bytes.bindMemory(to: UInt8.self).baseAddress, data.count, stale ? 1 : 0, &error)
                }
                guard ok != 0 else { throw self.failure(error) }
                let state = try self.snapshot()
                DispatchQueue.main.async { completion(state, nil) }
            } catch { let message = error.localizedDescription; DispatchQueue.main.async { completion(nil, message) } }
        }
    }

    func remoteSavedResult(sheet: String, source: String, data: Data, cells: [String], previous: Bool, document: UUID,
                           completion: @escaping (NotebookSnapshot?, String?) -> Void) {
        queue.async {
            do {
                guard self.document == document else { throw CancellationError() }
                var error: UnsafeMutablePointer<CChar>?
                let ok = data.withUnsafeBytes { bytes in
                    sputnik_notebook_remote_saved_result(self.handle, sheet, source, bytes.bindMemory(to: UInt8.self).baseAddress, data.count, cells.joined(separator: "\n"), previous ? 1 : 0, &error)
                }
                guard ok != 0 else { throw self.failure(error) }
                let state = try self.snapshot()
                DispatchQueue.main.async { completion(state, nil) }
            } catch { let message = error.localizedDescription; DispatchQueue.main.async { completion(nil, message) } }
        }
    }

    func remoteLive(_ data: Data, completion: @escaping (NotebookLiveSnapshot?, String?) -> Void) {
        liveQueue.async {
            do {
                var error: UnsafeMutablePointer<CChar>?
                let json = data.withUnsafeBytes { sputnik_notebook_remote_live($0.bindMemory(to: UInt8.self).baseAddress, data.count, &error) }
                guard let json else { throw self.failure(error) }
                defer { sputnik_notebook_string_free(json) }
                let state = try JSONDecoder().decode(NotebookLiveSnapshot.self, from: Data(String(cString: json).utf8))
                DispatchQueue.main.async { completion(state, nil) }
            } catch { let message = error.localizedDescription; DispatchQueue.main.async { completion(nil, message) } }
        }
    }

    func setPaused(_ value: Bool, document: UUID) {
        queue.async {
            guard self.document == document else { return }
            self.paused = value
        }
    }

    func pendingWatch(_ completion: @escaping (String?, String?) -> Void) {
        queue.async {
            guard !self.external, !self.paused, self.handle != nil else {
                DispatchQueue.main.async { completion(nil, nil) }; return
            }
            var error: UnsafeMutablePointer<CChar>?
            let pending = sputnik_notebook_worker_pending(self.handle, &error)
            let owner = pending.map { String(cString: $0) }
            sputnik_notebook_string_free(pending)
            let message = error.map { self.failure($0).localizedDescription }
            DispatchQueue.main.async { completion(owner, message) }
        }
    }

    func close(completion: @escaping () -> Void) {
        queue.async {
            self.retireHost { DispatchQueue.main.async { self.control = nil; completion() } }
        }
    }
}

final class NotebookModel: ObservableObject {
    let library: NotebookLibrary
    let audioSession = NotebookAudioSession()
    let runHistory = NotebookRunHistory()
    @Published private(set) var appResourcePolicy = NotebookResourcePolicy.appDefaults
    let resourceUsage = NotebookResourceUsage()
    private var resourceStopped = false
    private var resourceStopReason: String?
    var bookResourcePolicy: NotebookResourcePolicy { snapshot?.resource_policy ?? .init() }
    var effectiveResourcePolicy: NotebookResourcePolicy { bookResourcePolicy.applying(to: appResourcePolicy) }
    func setAppResourcePolicy(_ value: NotebookResourcePolicy) {
        guard value.validationError == nil else { error = value.validationError; return }
        appResourcePolicy = value
        applyResourcePolicy()
    }
    func setBookResourcePolicy(_ value: NotebookResourcePolicy, completion: @escaping (Bool) -> Void) {
        guard value.validationError == nil else { error = value.validationError; completion(false); return }
        perform("resource_policy", text: value.json) { [weak self] saved in
            self?.applyResourcePolicy()
            completion(saved)
        }
    }
    private func applyResourcePolicy() {
        runHistory.policy = effectiveResourcePolicy
        remote.resourcePolicy = appResourcePolicy
        remote.bookResourcePolicy = bookResourcePolicy
        if remote.connected { remote.updateResourcePolicy() }
    }
    private func checkResourceExecution() -> Bool {
        if let reason = resourceUsage.reason(effectiveResourcePolicy) { error = reason; return false }
        return true
    }
    private func meterResources() {
        do { try resourceUsage.checkpoint() }
        catch { self.error = error.localizedDescription; resourceStopped = true; stopExecution(force: true); return }
        if !resourceStopped, let reason = resourceUsage.reason(effectiveResourcePolicy) {
            resourceStopped = true; resourceStopReason = reason
            for key in periodicStates.keys { periodicStates[key]?.pause() }
            stopExecution(force: true)
            error = reason
        }
    }
    var pendingRunHistory: [String: NotebookRunStart] = [:]
    let workerExecutable: String?
    let remote: NotebookRemoteController
    init(workerExecutable: String? = nil, remoteExecutable: String? = nil, remoteStorage: URL? = nil,
         library: NotebookLibrary = NotebookLibrary(defaults: nil)) {
        self.library = library
        self.workerExecutable = workerExecutable ?? Bundle.main.executableURL?
            .deletingLastPathComponent().appendingPathComponent("sputnik-notebook-worker").path
        self.remote = NotebookRemoteController(executable: remoteExecutable, storage: remoteStorage)
        remote.onError = { [weak self] in self?.error = $0 }
        remote.onExternal = { [weak self] enabled in
            guard let self else { return }
            if enabled { self.packageRuntime.stopAll() }
            self.refreshComponentPackages()
            self.livePollGeneration &+= 1; self.liveCells = [:]
            self.executingCells = [:]
            self.retainedResults = [:]; self.suppressedResults = []; self.observedResetEpochs = []
            self.remoteResultRuns = [:]; self.invalidatedResults = []
            self.pendingExecutionDiagnostics = []
            self.diagnosticGrants = [:]
            self.worker.setExternal(enabled, document: self.documentIdentity)
        }
        remote.onChange = { [weak self] in self?.remoteChanged() }
        remote.onMissingPackages = { [weak self] in
            guard let self, !self.showDependencies else { return }
            self.showMissingPackages = true
        }
        remote.onResultReset = { [weak self] sheet in self?.discardResults(in: "sheet:" + sheet) }
        remote.focusedSheet = { [weak self] in
            guard let tab = self?.focusedSheet else { return nil }
            return String(tab.id.dropFirst(6))
        }
        remote.exportSnapshot = { [weak self] in
            guard let self else { throw CancellationError() }
            let identity = self.documentIdentity
            let edits = self.drafts.map { SourceEdit(key: $0.key, draft: $0.value) }
            return try await withCheckedThrowingContinuation { continuation in
                self.worker.export(edits: edits, document: identity, bookmarks: self.bookmarkPayload) { exported, state, error in
                    guard self.documentIdentity == identity, !self.closing else { continuation.resume(throwing: CancellationError()); return }
                    if let state { self.accept(state) }
                    if let exported { continuation.resume(returning: exported) }
                    else { continuation.resume(throwing: NotebookRemoteFailure(status: 0, message: error ?? "Cannot export notebook.")) }
                }
            }
        }
        remote.restoreSnapshot = { [weak self] exported in
            guard let self else { throw CancellationError() }
            let identity = self.documentIdentity
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                self.worker.restore(exported, document: identity) { state, error in
                    guard self.documentIdentity == identity, !self.closing else { continuation.resume(throwing: CancellationError()); return }
                    if let state { self.accept(state, replaceBookmarks: true) }
                    if let error { continuation.resume(throwing: NotebookRemoteFailure(status: 0, message: error)) }
                    else { continuation.resume() }
                }
            }
        }
        remote.importSavedResult = { [weak self] sheet, document, data, cells, previous in
            guard let self else { throw CancellationError() }
            let identity = self.documentIdentity
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                self.worker.remoteSavedResult(sheet: sheet, source: document, data: data, cells: cells, previous: previous, document: identity) { state, error in
                    guard self.documentIdentity == identity, !self.closing else { continuation.resume(throwing: CancellationError()); return }
                    if let state { self.accept(state) }
                    if let error { continuation.resume(throwing: NotebookRemoteFailure(status: 0, message: error)) }
                    else { continuation.resume() }
                }
            }
        }
        remote.importResult = { [weak self] sheet, run, document, data, stale in
            guard let self else { throw CancellationError() }
            let identity = self.documentIdentity
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                self.worker.remoteResult(sheet: sheet, source: document, data: data, stale: stale, document: identity) { state, error in
                    guard self.documentIdentity == identity, !self.closing else { continuation.resume(throwing: CancellationError()); return }
                    if let state {
                        let latest = self.remote.runs.last { $0.sheet == sheet }?.id == run
                        self.accept(state, freshResultsFor: latest ? ["sheet:" + sheet] : [])
                        self.finishRunHistory(tab: "sheet:" + sheet, state: state, remoteID: run, remoteDocument: document)
                        if self.liveTab == "sheet:" + sheet { self.liveCells = [:] }
                    }
                    if let error { continuation.resume(throwing: NotebookRemoteFailure(status: 0, message: error)) }
                    else { continuation.resume() }
                }
            }
        }
        remote.importCellInputs = { [weak self] values in
            guard let self else { throw CancellationError() }
            let identity = self.documentIdentity
            let projectValues = values.filter { $0.key.hasPrefix("project:") }
            if !projectValues.isEmpty {
                let text = String(decoding: try JSONEncoder().encode(projectValues), as: UTF8.self)
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    self.worker.execute(edits: [], document: identity, action: "restore_inputs", tab: "", cell: "", text: text) { state, failure in
                        guard self.documentIdentity == identity, self.remote.isSelected else { continuation.resume(throwing: CancellationError()); return }
                        if let state { self.accept(state) }
                        if let failure { continuation.resume(throwing: NotebookRemoteFailure(status: 422, message: failure)) }
                        else { continuation.resume() }
                    }
                }
            }
            for tab in self.snapshot?.tabs ?? [] where tab.kind == "sheet" {
                for cell in tab.cells {
                    var edits: [String: String] = [:]
                    for input in cell.cell_inputs ?? [] {
                        if let value = values[cell.id + ":" + input.id], value != input.value_json { edits[input.id] = value }
                    }
                    guard !edits.isEmpty else { continue }
                    let text = String(decoding: try JSONEncoder().encode(edits), as: UTF8.self)
                    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                        self.worker.execute(edits: [], document: identity, action: "set_cell_inputs", tab: tab.id, cell: cell.id, text: text) { state, failure in
                            guard self.documentIdentity == identity, self.remote.isSelected else { continuation.resume(throwing: CancellationError()); return }
                            if let state { self.accept(state) }
                            if let failure { continuation.resume(throwing: NotebookRemoteFailure(status: 422, message: failure)) }
                            else { continuation.resume() }
                        }
                    }
                }
            }
        }
        remote.importLive = { [weak self] sheet, data in
            guard let self else { throw CancellationError() }
            let identity = self.documentIdentity, generation = self.livePollGeneration
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                self.worker.remoteLive(data) { state, error in
                    guard self.documentIdentity == identity, generation == self.livePollGeneration, !self.closing else { continuation.resume(throwing: CancellationError()); return }
                    if let state, self.remote.runs.contains(where: { $0.sheet == sheet && $0.active }) {
                        self.liveTab = "sheet:" + sheet
                        if state.telemetry_updated == true, let telemetry = state.telemetry { self.runtimeTelemetry["sheet:" + sheet] = telemetry; self.runtimeSampleDates["sheet:" + sheet] = Date() }
                        self.liveCells = Dictionary(uniqueKeysWithValues: state.cells.map { ($0.id, $0) })
                        self.liveReceived = Dictionary(uniqueKeysWithValues: state.cells.map { ($0.id, ProcessInfo.processInfo.systemUptime) })
                        for cell in state.cells where cell.audio_controls_updated == true { self.audioSession.apply(cell.audio_controls ?? [], tab: "sheet:" + sheet) }
                        self.updateExecutingCell(state.executing_cell, tab: "sheet:" + sheet)
                        self.publishLive(tab: "sheet:" + sheet, cells: state.cells, telemetry: state.telemetry_updated == true)
                    }
                    if let error { continuation.resume(throwing: NotebookRemoteFailure(status: 0, message: error)) }
                    else { continuation.resume() }
                }
            }
        }
    }
    private func remoteChanged() {
        if remote.hasMissingPackages != hadMissingPackages {
            hadMissingPackages = remote.hasMissingPackages
            showMissingPackages = hadMissingPackages && !showDependencies
        }
        if remote.isSelected {
            periodicTimer?.invalidate(); periodicTimer = nil
            for key in periodicStates.keys { periodicStates[key]?.pause() }
            executionTimer?.invalidate(); executionTimer = nil
            if executingWorker && !remote.active { freezeLiveTiming() }
            executingWorker = remote.active
            executingTargetID = remote.runs.last(where: { $0.active && $0.board != nil }).flatMap { run in
                guard let board = run.board, let component = run.component else { return nil }; return board + ":" + component
            }
            let activeTabs = Set(remote.runs.filter(\.active).map { "sheet:" + $0.sheet })
            executingCells = executingCells.filter { activeTabs.contains($0.key) }
            for run in remote.runs where run.active { updateExecutingCell(run.executingCell, tab: "sheet:" + run.sheet) }
            let latestRuns = Dictionary(remote.runs.map { ($0.sheet, $0) }, uniquingKeysWith: { _, latest in latest })
            for run in latestRuns.values where remoteResultRuns[run.sheet] != run.id {
                remoteResultRuns[run.sheet] = run.id
                if run.active && run.board == nil { clearExecutionErrors(in: ["sheet:" + run.sheet]) }
                for cell in snapshot?.tabs.first(where: { $0.id == "sheet:" + run.sheet })?.cells ?? [] {
                    invalidatedResults.insert(SourceKey(tab: "sheet:" + run.sheet, cell: cell.id))
                }
            }
            for runtime in remote.runtimes {
                if let epoch = runtime["epoch"] as? String, let sheet = runtime["sheet_id"] as? String,
                   remote.resetEpochs.contains(epoch),
                   observedResetEpochs.insert(epoch).inserted { discardResults(in: "sheet:" + sheet) }
            }
            let state = remote.runs.last(where: { $0.active })?.state
            executionPhase = ["preparing": 1, "running": 2, "draining": 3, "stopping": 4, "terminating": 5][state ?? ""] ?? 0
        } else if !busy { executingWorker = false; executionPhase = 0 }
        checkPermissionHandoff()
        objectWillChange.send()
    }
    var isolatedExecution: Bool { remote.isSelected || workerExecutable != nil || worker.isolated }
    @Published private(set) var actionSignatures: [String: Data] = [:]
    @Published private(set) var componentUpdatedAt: [String: Date] = [:]
    @Published private(set) var executingTargetID: String?
    @Published private(set) var executionStarted: Date?
    @Published private(set) var executingWorker = false
    private(set) var workerLastContact: Date? = nil
    private(set) var runtimeTelemetry: [String: NotebookRuntimeTelemetry] = [:]
    private(set) var runtimeSampleDates: [String: Date] = [:]
    @Published private(set) var executionPhase = 0
    @Published private(set) var executingCells: [String: String] = [:]
    @Published private(set) var cellNavigation: NotebookCellNavigation?
    @Published private var selectedTabID: String?
    private var navigationRevision = 0
    private var executionTimer: Timer?
    private(set) var liveCells: [String: NotebookLiveCell] = [:]
    private var liveUpdateSignals: [LiveUpdateKey: NotebookLiveUpdates] = [:]
    func liveUpdates(in tab: NotebookTab, cell: NotebookCell? = nil,
                     kind: NotebookLiveUpdateKind = .presentation) -> NotebookLiveUpdates {
        let key = LiveUpdateKey(tab: tab.id, cell: cell?.id, kind: kind)
        if let updates = liveUpdateSignals[key] { return updates }
        let updates = NotebookLiveUpdates(); liveUpdateSignals[key] = updates
        return updates
    }
    private func publishLive(tab: String, cells: [NotebookLiveCell], telemetry: Bool) {
        func publish(_ kind: NotebookLiveUpdateKind, _ changed: [NotebookLiveCell]) {
            liveUpdateSignals[LiveUpdateKey(tab: tab, cell: nil, kind: kind)]?.publish()
            for cell in changed {
                liveUpdateSignals[LiveUpdateKey(tab: tab, cell: cell.id, kind: kind)]?.publish()
            }
        }
        publish(.presentation, cells)
        let charts = cells.filter { $0.charts_updated != false || $0.charts_reset == true }
        if !charts.isEmpty { publish(.charts, charts) }
        let images = cells.filter { $0.images_updated != false }
        if !images.isEmpty { publish(.images, images) }
        if telemetry { publish(.runtime, []) }
    }
    private var liveTab = ""
    private var liveReceived: [String: TimeInterval] = [:]
    private var nativeTrusted = false
    var hasNativeWorkerTrust: Bool { nativeTrusted && !remote.isSelected }
    private var livePollPending = false
    private var livePollGeneration = 0
    func liveCell(_ cell: NotebookCell, in tab: NotebookTab) -> NotebookLiveCell? {
        liveTab == tab.id ? liveCells[cell.id] : nil
    }
    private func pollLive() {
        guard !livePollPending else { return }
        livePollPending = true
        let generation = livePollGeneration
        worker.takeLive { [weak self] state in
            guard let self else { return }
            self.livePollPending = false
            guard generation == self.livePollGeneration, let state else { return }
            self.workerLastContact = Date()
            let owner = state.tab
            if let owner, !owner.isEmpty, owner != self.liveTab {
                self.liveTab = owner
                self.liveCells = [:]
            }
            if state.telemetry_updated == true, let telemetry = state.telemetry { self.runtimeTelemetry[owner ?? self.liveTab] = telemetry; self.runtimeSampleDates[owner ?? self.liveTab] = Date() }
            if self.executingWorker { self.updateExecutingCell(state.executing_cell, tab: owner ?? self.liveTab) }
            for var cell in state.cells {
                if cell.audio_controls_updated == true { self.audioSession.apply(cell.audio_controls ?? [], tab: owner ?? self.liveTab) }
                if let old = self.liveCells[cell.id] {
                    if cell.stopwatches_updated == false {
                        cell.stopwatches = old.stopwatches
                        cell.stopwatches_updated = old.stopwatches_updated
                    }
                    if cell.elapsed_ms == nil {
                        cell.elapsed_ms = old.elapsed_ms; cell.timing_running = old.timing_running
                        cell.environment_rebuild_ms = old.environment_rebuild_ms
                    }
                    if cell.output_updated == false { cell.output = old.output; cell.output_updated = old.output_updated }
                    if cell.displays_updated == false { cell.displays = old.displays }
                    if cell.progress_updated == false { cell.progress = old.progress }
                    if cell.audio_updated == false { cell.audio = old.audio; cell.audio_updated = old.audio_updated }
                    else if cell.audio_reset != true {
                        cell.audio = NotebookAudioStream.merge(old.audio ?? [], cell.audio ?? [])
                    }
                    if cell.images_updated == false {
                        cell.images = old.images
                        cell.images_updated = old.images_updated
                    }
                    if cell.charts_updated == false {
                        cell.charts = old.charts
                        cell.charts_updated = old.charts_updated
                    } else if cell.charts_reset != true && !cell.charts.isEmpty {
                        cell.charts = self.mergeLiveCharts(old.charts, cell.charts)
                    }
                }
                self.liveCells[cell.id] = cell
                self.liveReceived[cell.id] = ProcessInfo.processInfo.systemUptime
            }
            self.publishLive(tab: owner ?? self.liveTab, cells: state.cells, telemetry: state.telemetry_updated == true)
        }
    }
    func telemetry(in tab: NotebookTab) -> NotebookRuntimeTelemetry? {
        if let live = runtimeTelemetry[tab.id], live.sampled_ms > 0 { return live }
        if let saved = tab.telemetry, saved.sampled_ms > 0 { return saved }
        return nil
    }
    func output(for cell: NotebookCell, in tab: NotebookTab) -> [NotebookOutput] {
        if let live = liveCell(cell, in: tab), live.output_updated == true { return live.output ?? [] }
        return cell.output
    }
    func resourceSummary(in tab: NotebookTab) -> String {
        guard let telemetry = telemetry(in: tab) else { return "CPU / RAM / GPU: no telemetry" }
        let cpu = telemetry.cpu_percent.map { String(format: "%.1f%%", $0) } ?? "unavailable"
        let memory = telemetry.resident_bytes.map { ByteCountFormatter.string(fromByteCount: Int64(min($0, UInt64(Int64.max))), countStyle: .memory) } ?? "unavailable"
        let time = runtimeSampleDates[tab.id].map { " · " + $0.formatted(date: .omitted, time: .standard) } ?? " · last run"
        return "Worker CPU: " + cpu + " · RAM: " + memory + " · GPU: unavailable" + time
    }
    func audioInput(_ channel: String, sheet: String) -> NotebookAudioInput? {
        snapshot?.audio_inputs?.first { $0.id == channel && $0.sheet == sheet }
    }
    func editAudio(board: NotebookBoard, component: NotebookBoardComponent, data: Data, format: String, name: String, completion: @escaping (Bool) -> Void) {
        struct Edit: Encodable { let board: String, component: String, data: Data, format: String, name: String }
        do {
            let json = String(decoding: try JSONEncoder().encode(Edit(board: board.id, component: component.id, data: data, format: format, name: name)), as: UTF8.self)
            perform("audio_edit", text: json, completion: completion)
        } catch { self.error = error.localizedDescription; completion(false) }
    }
    func audioStreams(for cell: NotebookCell, in tab: NotebookTab) -> [NotebookAudioStream] {
        if let live = liveCell(cell, in: tab), live.audio_updated == true { return live.audio ?? [] }
        return cell.audio ?? []
    }
    private func mergeLiveCharts(_ previous: [NotebookLiveChart],
                                 _ updates: [NotebookLiveChart]) -> [NotebookLiveChart] {
        var charts = previous
        for update in updates {
            if let index = charts.firstIndex(where: { $0.id == update.id }) {
                if update.replace_chart {
                    charts[index] = update
                } else {
                    charts[index].points.append(contentsOf: update.points)
                    if charts[index].points.count > 65_536 {
                        charts[index].points.removeFirst(charts[index].points.count - 65_536)
                    }
                    charts[index].total_points = update.total_points
                    charts[index].replace_chart = true
                }
            } else {
                var initial = update
                initial.replace_chart = true
                charts.append(initial)
            }
        }
        return charts
    }
    var canEdit: Bool { !dependencyOperationActive && (!busy || executingWorker) }
    private func elapsed(_ milliseconds: UInt64, cellID: String, running: Bool) -> UInt64 {
        guard running, let received = liveReceived[cellID] else { return milliseconds }
        return milliseconds + UInt64(max(0, ProcessInfo.processInfo.systemUptime - received) * 1000)
    }
    func cellTiming(_ cell: NotebookCell, in tab: NotebookTab) -> NotebookElapsed? {
        if let live = liveCell(cell, in: tab), let milliseconds = live.elapsed_ms {
            let running = executingWorker && live.timing_running == true
            return NotebookElapsed(milliseconds: elapsed(milliseconds, cellID: cell.id, running: running), running: running, environmentRebuildMilliseconds: live.environment_rebuild_ms)
        }
        return cell.elapsed_ms.map { NotebookElapsed(milliseconds: $0, running: false, environmentRebuildMilliseconds: cell.environment_rebuild_ms) }
    }
    func stopwatches(in tab: NotebookTab, channel: String) -> (items: [NotebookStopwatch], running: Bool, stale: Bool) {
        let cells = tab.cells.reversed()
        // A current measurement takes precedence over another cell's saved
        // channel, including the shared default channel during Run All.
        let ordered = cells.filter { liveCell($0, in: tab)?.stopwatches_updated == true }
            + cells.filter { liveCell($0, in: tab)?.stopwatches_updated != true }
        for cell in ordered {
            let live = liveCell(cell, in: tab)
            let source = live?.stopwatches_updated == true ? live?.stopwatches ?? [] : cell.stopwatches ?? []
            let timers = source.filter { channel.isEmpty || $0.id == channel }
            if !timers.isEmpty {
                let running = executingWorker && live != nil && timers.contains { !$0.done }
                let items = timers.map { timer in
                    NotebookStopwatch(id: timer.id, elapsed_ms: elapsed(timer.elapsed_ms, cellID: cell.id, running: running && !timer.done), done: timer.done)
                }
                return (items, running, !running && figureIsStale(for: cell, in: tab))
            }
        }
        return ([], false, false)
    }
    private func freezeLiveTiming() {
        for (id, var cell) in liveCells {
            if let milliseconds = cell.elapsed_ms { cell.elapsed_ms = elapsed(milliseconds, cellID: id, running: cell.timing_running == true) }
            cell.stopwatches = cell.stopwatches?.map { NotebookStopwatch(id: $0.id, elapsed_ms: elapsed($0.elapsed_ms, cellID: id, running: !$0.done), done: $0.done) }
            liveCells[id] = cell
            liveReceived[id] = ProcessInfo.processInfo.systemUptime
        }
    }
    var canNavigate: Bool { snapshot != nil && !closing && canEdit && editorFailures.isEmpty }
    private func updateExecutingCell(_ cell: String?, tab: String) {
        guard let cell, !tab.isEmpty else { return }
        let next = cell.isEmpty ? nil : cell
        if executingCells[tab] != next { executingCells[tab] = next }
    }
    var executingCell: NotebookCellLocation? {
        let focused = activeBoard.flatMap { controller(for: $0) } ?? activeTab
        let tab = focused.flatMap { executingCells[$0.id] != nil ? $0.id : nil }
            ?? snapshot?.tabs.first(where: { executingCells[$0.id] != nil })?.id
        guard let tab, let cell = executingCells[tab],
              snapshot?.tabs.first(where: { $0.id == tab })?.cells.contains(where: { $0.id == cell }) == true else { return nil }
        return NotebookCellLocation(tab: tab, cell: cell)
    }
    var executingCellLabel: String? {
        guard let location = executingCell, let tab = snapshot?.tabs.first(where: { $0.id == location.tab }) else { return nil }
        return "\(tab.title) · \(tab.cellLabel(for: location.cell))"
    }
    func showExecutingCell() {
        guard canNavigate, let location = executingCell,
              let tab = snapshot?.tabs.first(where: { $0.id == location.tab }) else { return }
        selectTab(tab)
        selectedCellID = location.cell
        cellNavigation = NotebookCellNavigation(location: location)
    }
    func outputSource(_ output: NotebookOutput, in owner: NotebookTab) -> NotebookOutputSource? {
        guard let file = output.source_file, let line = output.source_line, line > 0 else { return nil }
        var target: (NotebookTab, NotebookCell, String)?
        if let cell = owner.cells.first(where: { file == "<isputnik-cell-\($0.id)>" }) {
            target = (owner, cell, owner.cellLabel(for: cell.id))
        } else {
            let sheets = (snapshot?.tabs ?? []).filter { $0.kind == "sheet" && $0.id != owner.id }
            let cells = sheets.flatMap { tab in tab.cells.filter { file == "<isputnik-cell-\($0.id)>" }.map { (tab, $0) } }
            if cells.count == 1 { target = (cells[0].0, cells[0].1, cells[0].0.title + " · " + cells[0].0.cellLabel(for: cells[0].1.id)) }
            if target == nil {
                let modules = (snapshot?.tabs ?? []).filter { $0.kind == "module" }
                    .sorted { ($0.module_path ?? "").count > ($1.module_path ?? "").count }
                if let tab = modules.first(where: { tab in
                    guard let path = tab.module_path, !path.isEmpty else { return false }
                    return file == path || file.hasSuffix("/" + path)
                }), let cell = tab.cells.first { target = (tab, cell, tab.module_path ?? tab.title) }
            }
        }
        guard let (tab, cell, label) = target else { return nil }
        let text = source(for: cell, in: tab)
        let range = NotebookSourceRange(start_line: line - 1, start_column: 0, end_line: line - 1, end_column: 0, whole_line: true)
        guard NotebookSourceLines(text).selection(for: range, in: text as NSString) != nil else { return nil }
        return NotebookOutputSource(tab: tab, cell: cell, source: text, label: label + ":\(line)", range: range)
    }

    func showOutputSource(_ target: NotebookOutputSource) {
        guard canNavigate, let tab = snapshot?.tabs.first(where: { $0.id == target.tab.id }),
              let cell = tab.cells.first(where: { $0.id == target.cell.id }),
              source(for: cell, in: tab).utf16.elementsEqual(target.source.utf16),
              NotebookSourceLines(target.source).selection(for: target.range, in: target.source as NSString) != nil else { return }
        navigationRevision &+= 1
        selectedTabID = tab.id; selectedBoardID = nil; bookPage = nil; selectedCellID = cell.id
        searchInspectionBoard = nil
        cellNavigation = NotebookCellNavigation(location: .init(tab: tab.id, cell: cell.id),
            selection: NotebookSourceSelection(source: target.source, range: target.range))
        requestSearchWindow?(false)
    }

    func showSource(_ range: NotebookSourceRange, cell: NotebookCell, tab: NotebookTab) {
        guard source(for: cell, in: tab).utf16.elementsEqual(cell.source.utf16),
              NotebookSourceLines(cell.source).selection(for: range, in: cell.source as NSString) != nil else { return }
        if activeTab?.id != tab.id || activeBoard != nil || bookPage != nil {
            selectTab(tab)
            guard activeTab?.id == tab.id, activeBoard == nil, bookPage == nil else { return }
        }
        selectedCellID = cell.id
        cellNavigation = NotebookCellNavigation(location: NotebookCellLocation(tab: tab.id, cell: cell.id),
            selection: NotebookSourceSelection(source: cell.source, range: range))
    }

    func environmentErrorSource(in tab: NotebookTab) -> (tab: NotebookTab, cell: NotebookCell, range: NotebookSourceRange)? {
        for error in tab.module_errors ?? [] {
            if let target = moduleErrorSource(error) { return target }
        }
        if tab.module_errors?.isEmpty == false { return nil }
        for cell in tab.cells where source(for: cell, in: tab).utf16.elementsEqual(cell.source.utf16) {
            guard let diagnostic = cell.diagnostics?.first(where: {
                $0.range != nil && !$0.message.isEmpty && tab.environment_error.contains($0.message)
            }), let range = diagnostic.range,
            NotebookSourceLines(cell.source).selection(for: range, in: cell.source as NSString) != nil else { continue }
            return (tab, cell, range)
        }
        // Bundled module diagnostics retain their source module and location
        // in the shared backend's summary, including across worker transport.
        let pattern = #"^Module '([^']+)': Cannot import .+ at .+:([0-9]+):([0-9]+)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .anchorsMatchLines),
              let match = regex.firstMatch(in: tab.environment_error, range: NSRange(tab.environment_error.startIndex..., in: tab.environment_error)),
              let moduleRange = Range(match.range(at: 1), in: tab.environment_error),
              let lineRange = Range(match.range(at: 2), in: tab.environment_error),
              let line = Int(tab.environment_error[lineRange]), line > 0,
              let module = snapshot?.tabs.first(where: { $0.id == "module:" + String(tab.environment_error[moduleRange]) }),
              let cell = module.cells.first,
              source(for: cell, in: module).utf16.elementsEqual(cell.source.utf16) else { return nil }
        let range = NotebookSourceRange(start_line: line - 1, start_column: 0, end_line: line - 1, end_column: 0, whole_line: true)
        guard NotebookSourceLines(cell.source).selection(for: range, in: cell.source as NSString) != nil else { return nil }
        return (module, cell, range)
    }

    private func moduleErrorSource(_ error: NotebookModuleError) -> (tab: NotebookTab, cell: NotebookCell, range: NotebookSourceRange)? {
        guard let tab = snapshot?.tabs.first(where: { $0.id == "module:" + error.module_id }),
              let cell = tab.cells.first,
              source(for: cell, in: tab).utf16.elementsEqual(error.source.utf16),
              cell.source.utf16.elementsEqual(error.source.utf16),
              let range = error.ranges.first(where: {
                  NotebookSourceLines(cell.source).selection(for: $0, in: cell.source as NSString) != nil
              }) else { return nil }
        return (tab, cell, range)
    }

    func sourceDiagnostics(for cell: NotebookCell, in tab: NotebookTab) -> [NotebookSourceDiagnostic] {
        var diagnostics = cell.diagnostics ?? []
        if tab.kind == "module" {
            for owner in snapshot?.tabs ?? [] {
                for error in owner.module_errors ?? [] where "module:" + error.module_id == tab.id &&
                    error.source.utf16.elementsEqual(cell.source.utf16) && source(for: cell, in: tab).utf16.elementsEqual(error.source.utf16) {
                    let messages = error.message.split(separator: "\n").map(String.init)
                    let additions = error.ranges.isEmpty
                        ? [NotebookSourceDiagnostic(message: error.message, range: nil)]
                        : error.ranges.enumerated().map { index, range in
                            NotebookSourceDiagnostic(message: messages.count == error.ranges.count ? messages[index] : error.message, range: range)
                        }
                    for diagnostic in additions where !diagnostics.contains(diagnostic) { diagnostics.append(diagnostic) }
                }
            }
        }
        return diagnostics
    }

    func diagnosticSource(_ diagnostic: NotebookSourceDiagnostic, cell: NotebookCell, tab: NotebookTab) -> (tab: NotebookTab, cell: NotebookCell, range: NotebookSourceRange)? {
        for error in tab.module_errors ?? [] where diagnostic.message.contains(error.message) || error.message.contains(diagnostic.message) {
            if let target = moduleErrorSource(error) { return target }
        }
        guard let range = diagnostic.range, source(for: cell, in: tab).utf16.elementsEqual(cell.source.utf16),
              NotebookSourceLines(cell.source).selection(for: range, in: cell.source as NSString) != nil else { return nil }
        return (tab, cell, range)
    }

    func executionIssues(in tab: NotebookTab) -> [NotebookExecutionIssue] {
        var issues = (tab.module_errors ?? []).map { error -> NotebookExecutionIssue in
            let target = moduleErrorSource(error)
            return NotebookExecutionIssue(title: "Module \(error.module_id)" + (target.map { " · Line \($0.range.start_line + 1)" } ?? ""),
                message: error.message, location: target.map { NotebookCellLocation(tab: $0.tab.id, cell: $0.cell.id) },
                source: target?.cell.source, range: target?.range)
        }
        if !tab.environment_error.isEmpty {
            if issues.isEmpty {
                let target = environmentErrorSource(in: tab)
                issues.append(NotebookExecutionIssue(title: "Sheet \(tab.title) · Code error", message: notebookEnvironmentMessage(tab.environment_error),
                    location: target.map { NotebookCellLocation(tab: $0.tab.id, cell: $0.cell.id) }, source: target?.cell.source, range: target?.range))
            }
            return issues
        }
        for cell in tab.cells {
            var diagnostics = sourceDiagnostics(for: cell, in: tab)
            if diagnostics.isEmpty && !cell.error.isEmpty { diagnostics = [NotebookSourceDiagnostic(message: cell.error, range: nil)] }
            for diagnostic in diagnostics where !issues.contains(where: { diagnostic.message.contains($0.message) }) {
                let target = diagnosticSource(diagnostic, cell: cell, tab: tab)
                issues.append(NotebookExecutionIssue(title: tab.kind == "module" ? "Module \(tab.title)" : "Sheet \(tab.title) · \(tab.cellLabel(for: cell.id))",
                    message: diagnostic.message, location: target.map { NotebookCellLocation(tab: $0.tab.id, cell: $0.cell.id) } ?? NotebookCellLocation(tab: tab.id, cell: cell.id),
                    source: target?.cell.source, range: target?.range))
            }
        }
        return issues
    }

    func showExecutionIssue(_ issue: NotebookExecutionIssue) {
        guard canNavigate, let location = issue.location,
              let tab = snapshot?.tabs.first(where: { $0.id == location.tab }),
              let cell = tab.cells.first(where: { $0.id == location.cell }) else { return }
        if let range = issue.range, issue.source?.utf16.elementsEqual(source(for: cell, in: tab).utf16) == true {
            showSource(range, cell: cell, tab: tab)
        } else {
            selectTab(tab)
            selectedCellID = cell.id
            cellNavigation = NotebookCellNavigation(location: location)
        }
    }
    private var currentRemoteRun: NotebookRemoteRun? {
        guard let sheet = remote.focusedSheet?() else { return nil }
        return remote.runs.last { $0.board == nil && $0.sheet == sheet && $0.active }
    }
    var executingCurrentWorker: Bool { remote.isSelected ? currentRemoteRun != nil : executingWorker }
    var canStop: Bool {
        if remote.isSelected { return remote.connected && currentRemoteRun.map { $0.state != "terminating" } == true }
        return executingWorker && executionPhase > 0 && executionPhase < 5
    }
    var canForceStop: Bool {
        if remote.isSelected { return remote.connected && currentRemoteRun != nil }
        return executingWorker && executionPhase > 0
    }
    var executionLabel: String {
        if remote.isSelected, let tab = focusedSheet,
           remote.runtimes.contains(where: { $0["sheet_id"] as? String == String(tab.id.dropFirst(6)) && $0["needs_restart"] as? Bool == true }) {
            return "Restart required"
        }
        if remote.isSelected {
            return ["preparing": "Preparing worker", "running": "Running", "draining": "Waiting for child tasks",
                    "stopping": "Stopping…", "terminating": "Terminating worker…"][currentRemoteRun?.state ?? ""]
                ?? remoteReadinessLabel
        }
        switch executionPhase {
        case 1: return "Preparing worker"
        case 2: return "Running"
        case 3: return "Waiting for child tasks"
        case 4: return "Stopping…"
        case 5: return "Terminating worker…"
        default: return "Ready"
        }
    }
    private var remoteReadinessLabel: String {
        if remote.remoteCoreUpdateMessage != nil { return "Update required" }
        if remote.hasMissingPackages { return "Dependencies required" }
        return "Ready"
    }
    func stopExecution(force: Bool = false, tab target: NotebookTab? = nil) {
        for key in pendingRunHistory.keys { pendingRunHistory[key]?.cancelled = true }
        if remote.isSelected {
            let tab = target ?? focusedSheet
            if let tab { remote.stop(sheet: String(tab.id.dropFirst(6)), force: force) }
            return
        }
        guard executingWorker else { return }
        if let key = executingPeriodicKey { periodicStates[key]?.pause() }
        if !worker.stop(force: force) { error = "Execution has already finished, or the stop request could not be delivered." }
        executionPhase = worker.phase
    }
    private func trackExecution(_ active: Bool) {
        let wasActive = executingWorker
        executionTimer?.invalidate(); executionTimer = nil
        if executingWorker && !active { freezeLiveTiming() }
        executingWorker = active; executionPhase = active ? 1 : 0
        guard active else {
            if wasActive { do { try resourceUsage.checkpoint(finish: true) } catch { self.error = error.localizedDescription } }
            executingCells = [:]; worker.finishExecution(); return
        }
        resourceStopped = false; resourceStopReason = nil; resourceUsage.begin()
        worker.prepareExecution()
        livePollGeneration += 1
        liveCells = [:]
        executingCells = [:]
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self else { return }
            let phase = self.worker.phase
            if self.executionPhase != phase { self.executionPhase = phase }
            self.meterResources()
            self.pollLive()
        }
        executionTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    @Published var snapshot: NotebookSnapshot?
    @Published var componentPackages: [NotebookComponentPackage] = []
    let packageRuntime = NotebookPackageRuntime()
    var packageHomeOverride: URL?
    var packageBoardDepth = 0
    @Published var busy = false
    @Published private(set) var opening: NotebookOpeningState?
    private(set) var lastOpenMetrics: NotebookOpenMetrics?
    @Published private var pendingImageSelections: [ImageSelectionKey: PendingImageSelection] = [:]
    @Published var dependencyOperationActive = false
    func pauseForDependencyChanges() {
        packageRuntime.stopAll()
        for key in periodicStates.keys { periodicStates[key]?.pause() }
    }
    @Published var error: String?
    @Published var selectedCellID = ""
    let search = NotebookSearchController()
    @Published var searchVisible = false
    @Published var searchBoardDraft: NotebookBoard?
    @Published private(set) var searchNavigation: NotebookSearchNavigation?
    @Published private(set) var bookmarks: [NotebookCodeBookmark] = []
    @Published var bookmarksVisible = false
    private var bookmarkStorageKey = ""
    private var bookmarksDocument: UUID?
    private var savedBookmarks: [NotebookCodeBookmark] = []
    private var legacyBookmarksPending = false
    private var bookmarkSources: [SourceKey: String] = [:]
    private var activeBookmark: String?
    var requestSearchWindow: ((Bool) -> Void)?
    private var searchInspectionBoard: String?
    @Published var selectedBoardID: String?
    @Published private(set) var boardWindowSheetID: String?
    @Published var boardWindowFocused = false
    @Published private var selectedBoardsBySheet: [String: String] = [:]
    @Published private(set) var bookPage: NotebookBookPage?
    @Published private(set) var markdownPaths: [String] = []
    @Published private(set) var markdownDrafts: [String: NotebookMarkdownDraft] = [:]
    @Published var importingBookFiles = false
    @Published private(set) var periodicStates: [String: NotebookPeriodicState] = [:]
    var periodicBoardVisible: String?
    private var periodicTimer: Timer?
    private var watchTimer: Timer?
    private var watchPollPending = false
    private func scheduleWatchPolling() {
        guard watchTimer == nil else { return }
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.pollWatch() }
        watchTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    private var canPollWatch: Bool {
        snapshot != nil && !busy && !dependencyOperationActive && !closing && !remote.isSelected && resourceUsage.reason(effectiveResourcePolicy) == nil &&
            editorFailures.isEmpty && !drafts.values.contains { $0.formatting == nil }
    }
    private func pollWatch() {
        guard canPollWatch, !watchPollPending else { return }
        watchPollPending = true
        let document = documentIdentity
        worker.pendingWatch { [weak self] owner, error in
            guard let self else { return }
            self.watchPollPending = false
            guard document == self.documentIdentity, self.canPollWatch else { return }
            if let error { self.error = error; return }
            if let tab = self.snapshot?.tabs.first(where: { $0.id == owner }) {
                self.perform("watch_run", tab: tab)
            }
        }
    }
    private var executingPeriodicKey: String?
    @Published var boardEditorOpen = false
    @Published private(set) var documentIdentity = UUID()
    @Published private var draftVersion = 0
    var requestNew: (() -> Void)?
    var requestOpen: (() -> Void)?
    var requestDependency: (() -> Void)?
    var requestSettings: ((String) -> Void)?
    @Published var showDependencies = false
    @Published var showPermissionReview = false
    private var permissionReviewTarget: String?

    private func checkPermissionHandoff() {
        guard let snapshot, !busy, !remote.busy, !closing,
              !remote.isSelected || remote.connected else { return }
        let identity = documentIdentity, execution = remote.selected
        let target = identity.uuidString + ":" + (execution ?? "local")
        guard permissionReviewTarget != target else { return }
        permissionReviewTarget = target
        Task { @MainActor in
            do {
                let requests = try NotebookPermissionRequests.read(from: URL(fileURLWithPath: snapshot.path))
                var missing = false
                for (key, required) in requests.workers where !required.isEmpty {
                    let settings: NotebookWorkerSettings
                    if key == "@book" { settings = try await bookWorkerSettings() }
                    else if let tab = snapshot.tabs.first(where: { $0.id == key }), !remote.isSelected || tab.kind == "sheet" {
                        settings = try await workerSettings(for: tab)
                    } else { continue }
                    if !(try missingWorkerGrants(required, from: settings.grants)).isEmpty { missing = true; break }
                }
                guard documentIdentity == identity, remote.selected == execution else { return }
                if missing { showPermissionReview = true }
            } catch {
                guard documentIdentity == identity, remote.selected == execution else { return }
                showPermissionReview = true
            }
        }
    }
    @Published var showMissingPackages = false
    private var hadMissingPackages = false

    func canRun(_ tab: NotebookTab, cell: NotebookCell? = nil) -> Bool {
        guard !busy, !dependencyOperationActive, !boardEditorOpen,
              cell == nil || cell?.kind == "code" else { return false }
        if remote.isSelected {
            if remote.runtimes.contains(where: {
                $0["sheet_id"] as? String == String(tab.id.dropFirst(6)) && $0["iteration_running"] as? Bool == true
            }) { return false }
            return remote.connected && !remote.busy && !remote.conflict && !remote.hasPending &&
                remote.remoteCoreUpdateMessage == nil && !remote.hasMissingPackages && !executingCurrentWorker && tab.kind == "sheet"
        }
        return !executingCurrentWorker && (cell == nil || tab.kind == "module" || !tab.environment_stale)
    }
    func canApplyModules(_ tab: NotebookTab) -> Bool {
        tab.kind == "sheet" && !busy && !closing && !dependencyOperationActive && !boardEditorOpen && !remote.isSelected
    }
    func iterationReady(_ tab: NotebookTab, cell: NotebookCell) -> Bool {
        if !remote.isSelected { return tab.iteration_cell == cell.id }
        return remote.runtimes.contains {
            $0["sheet_id"] as? String == String(tab.id.dropFirst(6)) &&
            ($0["iteration_ready"] as? [String] ?? []).contains(cell.id)
        }
    }
    func canCheckModule(_ tab: NotebookTab) -> Bool {
        tab.kind == "module" && !busy && !closing && !dependencyOperationActive && !boardEditorOpen
    }
    var onChange: (() -> Void)?
    private var drafts: [SourceKey: SourceDraft] = [:]
    private var retainedResults: [SourceKey: NotebookCellResult] = [:]
    private var suppressedResults = Set<SourceKey>()
    private var observedResetEpochs = Set<String>()
    private var remoteResultRuns: [String: String] = [:]
    private var invalidatedResults = Set<SourceKey>()
    private var pendingExecutionDiagnostics = Set<String>()
    private var diagnosticGrants: [String: [String]] = [:]
    var retainCellResults: Bool { snapshot?.retain_cell_results ?? true }
    func setRetainCellResults(_ enabled: Bool, completion: ((Bool) -> Void)? = nil) {
        perform("retain_cell_results", text: enabled ? "on" : "off", completion: completion)
    }
    private func discardResults(in tabID: String) {
        retainedResults = retainedResults.filter { $0.key.tab != tabID }
        for cell in snapshot?.tabs.first(where: { $0.id == tabID })?.cells ?? [] {
            suppressedResults.insert(SourceKey(tab: tabID, cell: cell.id))
        }
        objectWillChange.send()
    }
    private func reconcileResults(_ state: NotebookSnapshot, freshTabs: Set<String>) {
        let keys = Set(state.tabs.flatMap { tab in tab.cells.map { SourceKey(tab: tab.id, cell: $0.id) } })
        retainedResults = retainedResults.filter { keys.contains($0.key) }
        suppressedResults.formIntersection(keys)
        invalidatedResults.formIntersection(keys)
        if !retainCellResults { retainedResults = [:] }
        for tab in state.tabs {
            for cell in tab.cells where cell.ok {
                let key = SourceKey(tab: tab.id, cell: cell.id)
                let hasResult = !cell.result.isEmpty && cell.result != "not evaluated"
                if freshTabs.contains(tab.id) && !cell.dirty && !tab.environment_stale {
                    suppressedResults.remove(key)
                    invalidatedResults.remove(key)
                    if !hasResult { retainedResults.removeValue(forKey: key) }
                }
                guard hasResult else { continue }
                if retainCellResults && !suppressedResults.contains(key) {
                    retainedResults[key] = NotebookCellResult(text: cell.result, format: cell.result_format)
                }
            }
        }
    }
    // A native rich editor can contain a buffer that the portable format
    // cannot represent. Keep it protected even before it becomes a draft.
    private var editorFailures: [SourceKey: String] = [:]
    private var closing = false
    private var closeCompletions: [() -> Void] = []
    private lazy var worker = NotebookWorker(executable: workerExecutable,
        settingsURL: remote.storage.appendingPathComponent("local-worker-grants.json"))

    @MainActor func workerSettings(for tab: NotebookTab) async throws -> NotebookWorkerSettings {
        if remote.isSelected {
            guard tab.kind == "sheet" else { throw NotebookFailure(message: "Remote worker settings require a sheet.") }
            return try await remote.workerSettings(sheet: String(tab.id.dropFirst(6)))
        }
        let text = await withCheckedContinuation { continuation in worker.grants(tab: tab.id) { continuation.resume(returning: $0) } }
        let directory = await withCheckedContinuation { continuation in worker.grants(tab: "@environment:" + tab.id) { continuation.resume(returning: $0) } }
        let own = text.isEmpty ? [] : text.components(separatedBy: "\n")
        let book = tab.kind == "sheet" ? try await bookWorkerSettings().grants : []
        let effective = try normalizedWorkerGrants((own + book).joined(separator: "\n"))
        return NotebookWorkerSettings(environment_directory: directory, own_grants: own, inherited_grants: book,
            grants: effective.isEmpty ? [] : effective.components(separatedBy: "\n"), version: "", runtime_epoch: nil)
    }
    @MainActor func bookWorkerSettings() async throws -> NotebookWorkerSettings {
        if remote.isSelected { return try await remote.bookWorkerSettings() }
        let text = await withCheckedContinuation { c in worker.grants(tab: "@book") { c.resume(returning: $0) } }
        return NotebookWorkerSettings(grants: text.isEmpty ? [] : text.components(separatedBy: "\n"), version: "", runtime_epoch: nil)
    }
    @MainActor func configureBookWorkerGrants(_ grants: [String], settings: NotebookWorkerSettings) async throws {
        let text = try normalizedWorkerGrants(grants.joined(separator: "\n"))
        if remote.isSelected {
            try await remote.configureBookWorkerGrants(text.components(separatedBy: "\n").filter { !$0.isEmpty }, settings: settings)
        } else {
            let success = await withCheckedContinuation { c in perform("book_worker_grants", text: text) { c.resume(returning: $0) } }
            if !success { throw NotebookFailure(message: error ?? "Could not update notebook permissions.") }
            for key in periodicStates.keys { periodicStates[key]?.pause() }
        }
        for tab in snapshot?.tabs.filter({ $0.kind == "sheet" }) ?? [] {
            let effective = (try? await workerSettings(for: tab).grants) ?? grants
            acknowledgeWorkerGrants(effective, in: [tab.id])
        }
    }
    @MainActor func configureWorker(_ tab: NotebookTab, text: String, environmentDirectory: String? = nil, settings: NotebookWorkerSettings) async throws {
        let normalized = try normalizedWorkerGrants(text)
        let directory = environmentDirectory ?? settings.environment_directory ?? ""
        if remote.isSelected {
            guard tab.kind == "sheet" else { throw NotebookFailure(message: "Remote worker settings require a sheet.") }
            try await remote.configureWorker(sheet: String(tab.id.dropFirst(6)),
                grants: normalized.isEmpty ? [] : normalized.components(separatedBy: "\n"), environmentDirectory: directory, settings: settings)
        } else {
            let environmentSaved = await withCheckedContinuation { continuation in
                perform("worker_environment", tab: tab, text: directory) { continuation.resume(returning: $0) }
            }
            if !environmentSaved { throw NotebookFailure(message: error ?? "Could not update worker environment.") }
            let success = await withCheckedContinuation { continuation in
                perform("worker_grants", tab: tab, text: normalized) { continuation.resume(returning: $0) }
            }
            if !success { throw NotebookFailure(message: error ?? "Could not update worker settings.") }
            for board in snapshot?.boards ?? [] where "sheet:" + board.sheet == tab.id {
                for service in board.services { periodicStates[board.id + ":" + service.id]?.pause() }
            }
        }
        acknowledgeWorkerGrants(normalized.split(separator: "\n").map(String.init) + (settings.inherited_grants ?? []), in: [tab.id])
    }

    var activeTab: NotebookTab? { snapshot?.tabs.first { $0.id == (selectedTabID ?? snapshot?.selected_tab) } }
    var activeBoard: NotebookBoard? { snapshot?.boards?.first { $0.id == selectedBoardID } }
    func controller(for board: NotebookBoard) -> NotebookTab? {
        snapshot?.tabs.first { $0.id == "sheet:" + board.sheet }
    }
    private func preferredBoard(for sheetID: String) -> NotebookBoard? {
        let boards = snapshot?.boards ?? []
        let preferredID = selectedBoardsBySheet[sheetID]
        return boards.first { "sheet:" + $0.sheet == sheetID && $0.id == preferredID }
            ?? boards.first { "sheet:" + $0.sheet == sheetID }
    }
    var boardWindowSheet: NotebookTab? { snapshot?.tabs.first { $0.id == boardWindowSheetID } }
    var detachedBoard: NotebookBoard? { boardWindowSheetID.flatMap { preferredBoard(for: $0) } }
    private var focusedSheet: NotebookTab? {
        if let board = activeBoard { return controller(for: board) }
        if let tab = activeTab, tab.kind == "sheet" { return tab }
        return boardWindowSheet
    }
    private var boardToDetach: NotebookBoard? {
        guard bookPage == nil else { return nil }
        return activeBoard ?? activeTab.flatMap { preferredBoard(for: $0.id) }
    }
    var showsBoardWindowToggle: Bool { boardWindowSheetID != nil || boardToDetach != nil }
    var canToggleBoardWindow: Bool {
        !boardEditorOpen && !closing && (boardWindowSheetID != nil || (canNavigate && boardToDetach != nil))
    }
    func toggleBoardWindow() {
        guard canToggleBoardWindow else { return }
        if boardWindowSheetID != nil {
            let board = detachedBoard
            boardWindowSheetID = nil
            periodicBoardVisible = nil
            if bookPage == nil, let board, controller(for: board)?.id == activeTab?.id {
                selectedBoardID = board.id
            }
            return
        }
        guard let board = boardToDetach, let tab = controller(for: board) else { return }
        let detach = { [weak self] in
            guard let self else { return }
            self.selectedBoardsBySheet[tab.id] = board.id
            self.selectedBoardID = nil
            self.periodicBoardVisible = nil
            self.boardWindowSheetID = tab.id
        }
        if activeTab?.id == tab.id { detach() }
        else { selectTab(tab, completion: detach) }
    }

    private func updateBoardWindowSheet() {
        guard let paired = boardWindowSheetID else { return }
        if let tab = activeTab, tab.kind == "sheet" {
            if paired != tab.id { boardWindowSheetID = tab.id }
        } else if boardWindowSheet == nil {
            boardWindowSheetID = snapshot?.tabs.first { $0.kind == "sheet" }?.id
        }
    }
    func liveChart(_ id: String, in tab: NotebookTab) -> NotebookLiveChart? {
        chartSource(id, in: tab)?.chart
    }
    func liveChartIsStale(_ id: String, in tab: NotebookTab) -> Bool {
        guard let source = chartSource(id, in: tab) else { return false }
        return source.live && executingWorker ? false : figureIsStale(for: source.cell, in: tab)
    }
    private func chartSource(_ id: String, in tab: NotebookTab) -> (chart: NotebookLiveChart, cell: NotebookCell, live: Bool)? {
        for cell in tab.cells.reversed() {
            if liveTab == tab.id, let live = liveCells[cell.id], live.charts_updated == true {
                if let chart = live.charts.first(where: { $0.id == id }) { return (chart, cell, true) }
                continue
            }
            if let chart = cell.charts?.first(where: { $0.id == id }) { return (chart, cell, false) }
        }
        return nil
    }
    func imageSeries(_ id: String, in tab: NotebookTab) -> NotebookImageSeries? {
        if let source = imageSource(id, in: tab) { return source.series }
        guard let input = imageInput(id, in: tab) else { return nil }
        return NotebookImageSeries(id: id, caption: input.caption, images: input.images)
    }
    private func imageInput(_ id: String, in tab: NotebookTab) -> NotebookImageInput? {
        snapshot?.image_inputs?.first { "sheet:" + $0.sheet == tab.id && $0.id == id }
    }
    func imageSelection(_ id: String, in tab: NotebookTab) -> Int {
        pendingImageSelections[ImageSelectionKey(tab: tab.id, channel: id)]?.index ?? imageInput(id, in: tab)?.selected ?? 0
    }
    func selectImage(_ index: Int, channel: String, tab: NotebookTab, completion: ((Bool) -> Void)? = nil) {
        guard !busy, !closing, !dependencyOperationActive,
              snapshot?.tabs.contains(where: { $0.id == tab.id && $0.kind == "sheet" }) == true else { completion?(false); return }
        guard index >= 0 else { error = "Invalid image index."; completion?(false); return }
        let document = documentIdentity
        let key = ImageSelectionKey(tab: tab.id, channel: channel)
        let selection = PendingImageSelection(index: index)
        pendingImageSelections[key] = selection
        // Browsing is inert. Keep it on the serial owner without flushing
        // source drafts, rebuilding the full snapshot or changing global busy.
        worker.selectImage(index, channel: channel, tab: tab.id, document: document) { [weak self] failure in
            guard let self, self.documentIdentity == document, !self.closing else { completion?(false); return }
            if failure == nil, let position = self.snapshot?.image_inputs?.firstIndex(where: { "sheet:" + $0.sheet == tab.id && $0.id == channel }) {
                self.snapshot?.image_inputs?[position].selected = index
            }
            if self.pendingImageSelections[key]?.request == selection.request { self.pendingImageSelections.removeValue(forKey: key) }
            if let failure { self.error = failure }
            if failure == nil && self.remote.isSelected { self.remote.edited() }
            self.onChange?()
            completion?(failure == nil)
        }
    }
    func editImages(_ images: [NotebookFigurePanel], caption: String, selected: Int, board: NotebookBoard, component: NotebookBoardComponent,
                    completion: ((Bool) -> Void)? = nil) {
        struct Edit: Encodable {
            let board: String, component: String, caption: String, selected: Int, images: [NotebookFigurePanel]
        }
        do {
            let data = try JSONEncoder().encode(Edit(board: board.id, component: component.id, caption: caption,
                                                    selected: selected, images: images))
            perform("image_edit", text: String(decoding: data, as: UTF8.self)) { completion?($0) }
        } catch { self.error = error.localizedDescription; completion?(false) }
    }
    func imageSeriesIsStale(_ id: String, in tab: NotebookTab) -> Bool {
        guard let source = imageSource(id, in: tab) else { return false }
        return source.live && executingWorker ? false : figureIsStale(for: source.cell, in: tab)
    }
    private func imageSource(_ id: String, in tab: NotebookTab) -> (series: NotebookImageSeries, cell: NotebookCell, live: Bool)? {
        for cell in tab.cells.reversed() {
            if liveTab == tab.id, let live = liveCells[cell.id], live.images_updated == true {
                if let series = live.images?.first(where: { $0.id == id }) { return (series, cell, true) }
                continue
            }
            if let series = cell.images?.first(where: { $0.id == id }) { return (series, cell, false) }
        }
        return nil
    }
    func boardProgress(in tab: NotebookTab) -> [NotebookProgress] {
        var progress: [NotebookProgress] = []
        for cell in tab.cells {
            for item in liveCell(cell, in: tab)?.progress ?? cell.progress ?? [] {
                if let index = progress.firstIndex(where: { $0.id == item.id }) { progress[index] = item }
                else { progress.append(item) }
            }
        }
        return progress
    }
    func presentation(for cell: NotebookCell, in tab: NotebookTab) -> NotebookCellPresentation {
        let live = liveCell(cell, in: tab)
        let stale = figureIsStale(for: cell, in: tab)
        let pending = executingWorker && (executingTargetID == tab.id || executingCells[tab.id] != nil ||
            (remote.isSelected && remote.runs.contains { $0.active && "sheet:" + $0.sheet == tab.id }))
        let key = SourceKey(tab: tab.id, cell: cell.id)
        var result: NotebookCellResult?
        if !suppressedResults.contains(key) && !invalidatedResults.contains(key) && cell.ok && !cell.result.isEmpty && cell.result != "not evaluated" && !stale && !pending {
            result = NotebookCellResult(text: cell.result, format: cell.result_format)
        } else if retainCellResults && cell.previous_run == true {
            result = NotebookCellResult(text: cell.result, format: cell.result_format, previous: true)
        } else if retainCellResults, var previous = retainedResults[key] {
            previous.previous = true
            result = previous
        } else if retainCellResults && !suppressedResults.contains(key) && cell.ok && !cell.result.isEmpty && cell.result != "not evaluated" {
            result = NotebookCellResult(text: cell.result, format: cell.result_format, previous: true)
        }
        return NotebookCellPresentation(cell: cell, stale: stale,
            running: executingWorker && live != nil,
            result: result,
            progress: live?.progress ?? cell.progress ?? [],
            figures: (live?.displays.isEmpty == false ? live?.displays : cell.displays) ?? [])
    }
    /// Progress belongs to its publishing cell, not the first cell in the
    /// invocation. Only an unambiguous published source is safe to preselect.
    func suggestedProgressCell(in tab: NotebookTab) -> NotebookCell? {
        let providers = tab.cells.filter { $0.kind == "code" && !presentation(for: $0, in: tab).progress.isEmpty }
        return providers.count == 1 ? providers.first : nil
    }
    func selectBoard(_ board: NotebookBoard) {
        guard canNavigate, let tab = controller(for: board) else { return }
        searchInspectionBoard = nil
        selectedBoardsBySheet[tab.id] = board.id
        if boardWindowSheetID != nil {
            if activeTab?.id != tab.id || bookPage != nil { selectTab(tab) }
            return
        }
        navigationRevision &+= 1
        bookPage = nil
        selectedBoardID = board.id
    }
    func setProjectInput(_ input: NotebookProjectInput, text: String) {
        do {
            perform("set_input", text: try NotebookProjectInput.valueJSON(text, type: input.type),
                    commandCellID: input.id)
        } catch { self.error = error.localizedDescription }
    }
    func deleteProjectInput(_ input: NotebookProjectInput, completion: @escaping (Bool) -> Void) {
        perform("delete_input", commandCellID: input.id, completion: completion)
    }
    var nextSheetTitle: String {
        let titles = snapshot?.tabs.filter { $0.kind == "sheet" }.map(\.title) ?? []
        return "Sheet \(NotebookDefaultName.nextNumber(prefix: "Sheet", titles: titles))"
    }
    var nextSheetIdentifier: String {
        let titles = snapshot?.tabs.filter { $0.kind == "sheet" }.map(\.title) ?? []
        var number = NotebookDefaultName.nextNumber(prefix: "Sheet", titles: titles)
        let ids = Set(snapshot?.tabs.map(\.id) ?? [])
        while ids.contains("sheet:sheet_\(number)") { number += 1 }
        return "sheet_\(number)"
    }
    func setProjectInputs(_ values: [String: String], completion: @escaping (Bool) -> Void) {
        do {
            let data = try JSONEncoder().encode(values)
            perform("set_inputs", text: String(decoding: data, as: UTF8.self), completion: completion)
        } catch { self.error = error.localizedDescription; completion(false) }
    }
    func setCellInputs(_ values: [String: String], cell: NotebookCell, tab: NotebookTab, completion: @escaping (Bool) -> Void) {
        do {
            let data = try JSONEncoder().encode(values)
            perform("set_cell_inputs", tab: tab, cell: cell, text: String(decoding: data, as: UTF8.self), completion: completion)
        } catch { self.error = error.localizedDescription; completion(false) }
    }
    func saveCellUI(_ ui: NotebookCellUI, cell: NotebookCell, tab: NotebookTab, completion: @escaping (Bool) -> Void) {
        do {
            let data = try JSONEncoder().encode(ui)
            perform("save_cell_ui", tab: tab, cell: cell, text: String(decoding: data, as: UTF8.self), completion: completion)
        } catch { self.error = error.localizedDescription; completion(false) }
    }
    func cellChart(_ channel: String, cell: NotebookCell, tab: NotebookTab) -> NotebookLiveChart? {
        if let live = liveCell(cell, in: tab), live.charts_updated == true { return live.charts.first { $0.id == channel } }
        return cell.charts?.first { $0.id == channel }
    }
    func cellImages(_ channel: String, cell: NotebookCell, tab: NotebookTab) -> NotebookImageSeries? {
        if let live = liveCell(cell, in: tab), live.images_updated == true { return live.images?.first { $0.id == channel } }
        return cell.images?.first { $0.id == channel }
    }
    func saveBoard(_ board: NotebookBoard, completion: @escaping (Bool) -> Void) {
        do {
            let json = String(decoding: try JSONEncoder().encode(board.rowLayout), as: UTF8.self)
            perform("save_board", text: json) { [weak self] success in
                if success { self?.selectBoard(board) }
                completion(success)
            }
        } catch { self.error = error.localizedDescription; completion(false) }
    }

    var canReorderSidebar: Bool {
        canNavigate && !busy && !boardEditorOpen
    }
    func sidebarIDs(_ kind: String) -> [String] {
        if kind == "sheet" { return snapshot?.tabs.filter { $0.kind == "sheet" }.map { String($0.id.dropFirst(6)) } ?? [] }
        if kind == "board" { return snapshot?.boards?.map(\.id) ?? [] }
        return []
    }
    func sidebarMoveTarget(_ kind: String, id: String, offset: Int) -> String? {
        let ids = sidebarIDs(kind)
        guard let index = ids.firstIndex(of: id), ids.indices.contains(index + offset) else { return nil }
        return ids[index + offset]
    }
    @discardableResult
    func moveSidebarItem(_ kind: String, id: String, to target: String, completion: ((Bool) -> Void)? = nil) -> Bool {
        let ids = sidebarIDs(kind)
        guard canReorderSidebar, id != target, ids.contains(id), ids.contains(target) else { completion?(false); return false }
        perform("move_" + kind, text: target, commandCellID: id, completion: completion)
        return true
    }

    func invocationResult(_ key: String) -> NotebookPeriodicResult? {
        remote.isSelected ? remote.invocationResults[key] : snapshot?.periodic_results?.first { $0.id == key }
    }
    func periodicState(board: NotebookBoard, component: NotebookBoardComponent) -> NotebookPeriodicState {
        if remote.isSelected {
            var state = NotebookPeriodicState(settings: component.periodicSettings)
            if let saved = remote.services.first(where: { $0["board"] as? String == board.id && $0["component"] as? String == component.id }) {
                state.enabled = saved["enabled"] as? Bool ?? false; state.running = saved["running"] as? Bool ?? false
                state.runs = saved["runs"] as? Int ?? 0; state.failures = saved["failures"] as? Int ?? 0; state.skipped = saved["skipped"] as? Int ?? 0
                state.status = saved["status"] as? String ?? "Stopped"
                state.history = (saved["history"] as? [[String: Any]] ?? []).compactMap { item in
                    guard let id = item["id"] as? Int, let started = item["started"] as? Double, let duration = item["duration"] as? Double, let ok = item["ok"] as? Bool else { return nil }
                    return NotebookPeriodicRun(id: id, started: Date(timeIntervalSince1970: started), duration: duration, ok: ok, value: item["value"] as? String, error: item["error"] as? String)
                }
            }
            return state
        }
        return periodicStates[board.id + ":" + component.id] ?? NotebookPeriodicState(settings: component.periodicSettings)
    }
    func startPeriodic(board: NotebookBoard, component: NotebookBoardComponent) {
        searchInspectionBoard = nil
        if remote.isSelected {
            guard authorizeExecution() else { return }
            remote.invoke(board: board.id, component: component.id, operation: "start") { _ in }; return
        }
        guard !busy, !closing else { return }
        if let message = component.periodicSettings.validationError { error = message; return }
        guard !(snapshot?.tabs.contains { $0.kind == "module" && isModified($0) } ?? false) else {
            error = "Save modified module tabs before starting Periodic Work."; return
        }
        guard authorizeExecution() else { return }
        let key = board.id + ":" + component.id
        var state = periodicState(board: board, component: component)
        state.start(at: ProcessInfo.processInfo.systemUptime)
        periodicStates[key] = state
        schedulePeriodic()
    }
    func pausePeriodic(board: NotebookBoard, component: NotebookBoardComponent) {
        if remote.isSelected { remote.invoke(board: board.id, component: component.id, operation: "pause") { _ in }; return }
        let key = board.id + ":" + component.id
        periodicStates[key]?.pause()
        schedulePeriodic()
    }
    func runPeriodicOnce(board: NotebookBoard, component: NotebookBoardComponent) {
        if remote.isSelected {
            guard authorizeExecution() else { return }
            remote.invoke(board: board.id, component: component.id, operation: "once") { _ in }; return
        }
        guard !busy, !closing, component.periodicSettings.validationError == nil else { return }
        guard !(snapshot?.tabs.contains { $0.kind == "module" && isModified($0) } ?? false) else {
            error = "Save modified module tabs before running Periodic Work."; return
        }
        guard authorizeExecution() else { return }
        let key = board.id + ":" + component.id
        if periodicStates[key] == nil { periodicStates[key] = NotebookPeriodicState(settings: component.periodicSettings) }
        invokePeriodic(board: board, component: component, explicit: true)
    }
    func clearPeriodicHistory(board: NotebookBoard, component: NotebookBoardComponent) {
        if remote.isSelected { remote.invoke(board: board.id, component: component.id, operation: "clear") { _ in }; return }
        periodicStates[board.id + ":" + component.id]?.history.removeAll()
    }
    private func reconcilePeriodic() {
        let components = (snapshot?.boards ?? []).flatMap { board in
            board.services.filter { $0.kind == "periodic_work" }.map { (board.id + ":" + $0.id, $0.periodicSettings) }
        }
        let settings = Dictionary(uniqueKeysWithValues: components)
        periodicStates = periodicStates.filter { settings[$0.key] != nil }
        for (key, state) in periodicStates where settings[key] != state.settings {
            var updated = state
            updated.pause(); updated.settings = settings[key]!
            updated.history = updated.history.filter { $0.ok ? updated.settings.storeValues : updated.settings.storeErrors }
            if updated.settings.retention == "none" { updated.history.removeAll() }
            else if updated.settings.retention == "tail" && updated.history.count > updated.settings.tailLimit {
                updated.history.removeFirst(updated.history.count - updated.settings.tailLimit)
            }
            updated.status = "Settings changed · Start to resume"
            periodicStates[key] = updated
        }
    }
    private func schedulePeriodic() {
        periodicTimer?.invalidate(); periodicTimer = nil
        guard !closing, !remote.isSelected, periodicStates.values.contains(where: \.enabled) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let deadline = periodicStates.values.filter { $0.enabled && !$0.running }.compactMap(\.nextDeadline).min()
        let delay = max(0.01, min(0.25, (deadline ?? now + 0.25) - now))
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in self?.tickPeriodic() }
        RunLoop.main.add(timer, forMode: .common); periodicTimer = timer
    }
    private func tickPeriodic() {
        let now = ProcessInfo.processInfo.systemUptime
        let keys = periodicStates.keys.sorted {
            let left = periodicStates[$0]?.nextDeadline ?? .infinity
            let right = periodicStates[$1]?.nextDeadline ?? .infinity
            return left == right ? $0 < $1 : left < right
        }
        for key in keys {
            guard var state = periodicStates[key], state.enabled, !state.running,
                  let board = snapshot?.boards?.first(where: { key.hasPrefix($0.id + ":") }),
                  let component = board.services.first(where: { key == board.id + ":" + $0.id }) else { continue }
            if (state.settings.pauseWhenHidden && periodicBoardVisible != board.id) || boardEditorOpen || searchInspectionBoard == board.id {
                state.nextDeadline = nil; state.status = "Waiting for board"
                periodicStates[key] = state; continue
            }
            if state.nextDeadline == nil { state.nextDeadline = now + state.settings.period; state.status = "Waiting" }
            if snapshot?.tabs.contains(where: { $0.kind == "module" && isModified($0) }) == true {
                state.pause(); state.status = "Modules changed · Start after saving"
                periodicStates[key] = state; continue
            }
            guard let deadline = state.nextDeadline, deadline <= now else { periodicStates[key] = state; continue }
            if busy || drafts.values.contains(where: { $0.formatting == nil }) || !editorFailures.isEmpty {
                state.skipBusyTicks(at: now); periodicStates[key] = state; continue
            }
            periodicStates[key] = state
            invokePeriodic(board: board, component: component, explicit: state.needsExplicitRun)
            break
        }
        schedulePeriodic()
    }
    private func invokePeriodic(board: NotebookBoard, component: NotebookBoardComponent, explicit: Bool) {
        let key = board.id + ":" + component.id
        guard var state = periodicStates[key], !state.running, let tab = controller(for: board) else { return }
        state.running = true; state.needsExplicitRun = false; state.status = "Running"
        periodicStates[key] = state; executingPeriodicKey = key
        let start = ProcessInfo.processInfo.systemUptime, date = Date()
        perform(explicit ? "periodic_run" : "periodic_tick", tab: tab, text: board.id, commandCellID: component.id) { [weak self] success in
            guard let self else { return }
            self.executingPeriodicKey = nil
            guard var state = self.periodicStates[key] else { self.schedulePeriodic(); return }
            let result = self.snapshot?.periodic_results?.first { $0.id == key }
            let ok = success && result?.ok == true
            state.complete(start: start, end: ProcessInfo.processInfo.systemUptime, date: date, ok: ok,
                value: result?.result ?? "", error: success ? result?.error ?? "No execution result" : self.error ?? "Execution failed")
            // Configuration/module/worker failures require explicit recovery.
            if !success { state.pause(); state.status = "Execution failed · Start to retry" }
            self.periodicStates[key] = state
            self.schedulePeriodic()
        }
    }
    var selectedCell: NotebookCell? {
        activeTab?.cells.first { $0.id == selectedCellID } ?? activeTab?.cells.first
    }
    var hasUnsavedChanges: Bool {
        bookmarksModified || !drafts.isEmpty || !editorFailures.isEmpty || (snapshot?.modified_count ?? 0) != 0 ||
            markdownDrafts.values.contains(where: \.modified)
    }

    var bookFiles: NotebookBookFiles? {
        snapshot.map { NotebookBookFiles(root: URL(fileURLWithPath: $0.path, isDirectory: true)) }
    }

    func selectBookPage(_ page: NotebookBookPage) {
        guard canNavigate, let files = bookFiles else { return }
        if case .markdown(let path) = page, markdownDrafts[path]?.modified != true {
            do {
                let source = try files.readMarkdown(path)
                markdownDrafts[path] = NotebookMarkdownDraft(saved: source, source: source)
            } catch { self.error = error.localizedDescription; return }
        }
        navigationRevision &+= 1
        selectedBoardID = nil
        bookPage = page
    }

    func createMarkdown(_ name: String) {
        guard !busy, canNavigate, let files = bookFiles else { return }
        do {
            let path = try files.newMarkdown(name)
            bookFilesChanged()
            selectBookPage(.markdown(path))
        } catch { self.error = error.localizedDescription }
    }

    func editMarkdown(_ path: String, source: String) {
        guard markdownDrafts[path] != nil else { return }
        markdownDrafts[path]?.source = source
        onChange?()
    }

    func revealBookFile(_ path: String) {
        guard let files = bookFiles else { return }
        do {
            let url = try files.url(path)
            NSWorkspace.shared.activateFileViewerSelecting([FileManager.default.fileExists(atPath: url.path) ? url : files.root])
        } catch { self.error = error.localizedDescription }
    }

    func bookFilesChanged() {
        do { markdownPaths = try bookFiles?.markdownFiles() ?? [] }
        catch { self.error = error.localizedDescription }
        remote.edited()
    }

    private func saveMarkdown(_ paths: [String]) throws {
        guard let files = bookFiles else { return }
        for path in paths {
            guard let draft = markdownDrafts[path], draft.modified else { continue }
            try files.saveMarkdown(path, draft: draft)
            markdownDrafts[path] = NotebookMarkdownDraft(saved: draft.source, source: draft.source)
            onChange?()
            remote.edited()
        }
    }
    func isModified(_ tab: NotebookTab) -> Bool {
        tab.modified || drafts.keys.contains { $0.tab == tab.id } || editorFailures.keys.contains { $0.tab == tab.id }
    }
    func source(for cell: NotebookCell, in tab: NotebookTab) -> String {
        drafts[SourceKey(tab: tab.id, cell: cell.id)]?.source ?? cell.source
    }

    func bookmarkTarget(_ bookmark: NotebookCodeBookmark) -> (NotebookTab, NotebookCell)? {
        guard let tab = snapshot?.tabs.first(where: { $0.id == bookmark.tab }),
              let cell = tab.cells.first(where: { tab.kind == "module" || ($0.id == bookmark.cell && $0.kind == "code") }) else { return nil }
        return (tab, cell)
    }
    func bookmarkLabel(_ bookmark: NotebookCodeBookmark) -> String {
        guard let (tab, _) = bookmarkTarget(bookmark) else { return "\(bookmark.tab) · Cell \(bookmark.cell) · Unavailable" }
        return "\(tab.title)\(tab.kind == "module" ? "" : " · Cell \(bookmark.cell)") · Line \(bookmark.line + 1)"
    }
    func bookmarkLines(cell: NotebookCell, tab: NotebookTab) -> Set<Int> {
        Set(bookmarks.filter { $0.tab == tab.id && $0.cell == (tab.kind == "module" ? "" : cell.id) }.map(\.line))
    }
    func toggleBookmark(line: Int, cell: NotebookCell, tab: NotebookTab) {
        guard snapshot != nil, canEdit, !boardEditorOpen else { return }
        let cellID = tab.kind == "module" ? "" : cell.id
        if let existing = bookmarks.first(where: { $0.tab == tab.id && $0.cell == cellID && $0.line == line }) {
            removeBookmark(existing.id); return
        }
        guard bookmarks.count < 2000 else { error = "Remove a bookmark before adding more (limit: 2000)."; return }
        let bookmark = NotebookCodeBookmark.at(tab: tab.id, cell: cellID, source: source(for: cell, in: tab), line: line)
        activeBookmark = bookmark.id; bookmarks.append(bookmark); saveBookmarks()
    }
    func removeBookmark(_ id: String) {
        guard canEdit, !boardEditorOpen else { return }
        bookmarks.removeAll { $0.id == id }; saveBookmarks()
    }
    var bookmarksModified: Bool { bookmarks != savedBookmarks }
    private var bookmarkPayload: String? {
        guard bookmarks != (snapshot?.bookmarks ?? []) else { return nil }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(bookmarks)).map { String(decoding: $0, as: UTF8.self) }
    }
    private func saveBookmarks() {
        draftVersion &+= 1
        onChange?()
        remote.edited()
    }
    private func updateBookmarks(source: String, oldSource: String?, cell: String, tab: String) {
        let updated = bookmarks.map { $0.tab == tab && $0.cell == cell ? $0.rebased(from: oldSource, to: source) : $0 }
        var seen = Set<String>()
        let unique = updated.filter { seen.insert("\($0.tab.utf8.count):\($0.tab)\($0.cell.utf8.count):\($0.cell):\($0.line)").inserted }
        if unique != bookmarks { bookmarks = unique; saveBookmarks() }
        bookmarkSources[SourceKey(tab: tab, cell: cell)] = source
    }
    private func reconcileBookmarks(replace: Bool = false) {
        guard let snapshot else { return }
        let key = "sputnik.code-bookmarks.v1:" + URL(fileURLWithPath: snapshot.path).standardizedFileURL.path
        if bookmarksDocument != documentIdentity || replace {
            bookmarksDocument = documentIdentity
            bookmarkStorageKey = key; bookmarkSources = [:]; activeBookmark = nil; bookmarksVisible = false
            savedBookmarks = snapshot.saved_bookmarks ?? []; bookmarks = snapshot.bookmarks ?? []
            let legacy = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([NotebookCodeBookmark].self, from: $0) } ?? []
            for item in legacy where !bookmarks.contains(where: { $0.id == item.id || ($0.tab == item.tab && $0.cell == item.cell && $0.line == item.line) }) {
                if bookmarks.count < 2000 { bookmarks.append(item) }
            }
            legacyBookmarksPending = !legacy.isEmpty && legacy.allSatisfy { item in
                bookmarks.contains { $0.id == item.id || ($0.tab == item.tab && $0.cell == item.cell && $0.line == item.line) }
            }
        }
        for tab in snapshot.tabs {
            for cell in tab.cells where tab.kind == "module" || cell.kind == "code" {
                let cellID = tab.kind == "module" ? "" : cell.id
                let source = source(for: cell, in: tab), old = bookmarkSources[SourceKey(tab: tab.id, cell: cellID)]
                if old != source { updateBookmarks(source: source, oldSource: old, cell: cellID, tab: tab.id) }
            }
        }
    }
    @discardableResult
    func revealBookmark(_ bookmark: NotebookCodeBookmark) -> Bool {
        guard canNavigate, !boardEditorOpen, let (tab, cell) = bookmarkTarget(bookmark) else { return false }
        let source = source(for: cell, in: tab)
        navigationRevision &+= 1
        selectedTabID = tab.id; selectedBoardID = nil; bookPage = nil; selectedCellID = cell.id
        cellNavigation = NotebookCellNavigation(location: .init(tab: tab.id, cell: cell.id),
            selection: .init(source: source, characters: bookmark.selection(in: source)))
        activeBookmark = bookmark.id
        requestSearchWindow?(false)
        return true
    }
    func advanceBookmark(_ direction: Int) {
        let available = bookmarks.filter { bookmarkTarget($0) != nil }
        guard !available.isEmpty else { return }
        let current = available.firstIndex { $0.id == activeBookmark }
        let next = current.map { ($0 + direction + available.count) % available.count } ?? (direction < 0 ? available.count - 1 : 0)
        _ = revealBookmark(available[next])
    }

    // Return the values that a text block may interpolate. Values are
    // collected in source order: a later successful module cell shadows an
    // earlier one, and a later stale/uninitialized provider must shadow it as
    // well so that an old value is never exposed as current by accident.
    func textVariables(before cell: NotebookCell,
                       in tab: NotebookTab) -> [NotebookTextVariable] {
        guard let targetIndex = tab.cells.firstIndex(where: { $0.id == cell.id }) else {
            return []
        }
        return textVariables(in: tab, beforeIndex: targetIndex)
    }

    /// Board-owned text is after the controller's code, rather than after a
    /// synthetic sheet cell. Both hosts use the same name/staleness resolver.
    func textVariables(in tab: NotebookTab) -> [NotebookTextVariable] {
        textVariables(in: tab, beforeIndex: tab.cells.count)
    }

    private func textVariables(in tab: NotebookTab, beforeIndex targetIndex: Int) -> [NotebookTextVariable] {
        var hasStalePredecessor = tab.environment_stale
        var variables: [String: NotebookTextVariable] = [:]

        for index in tab.cells.indices where index < targetIndex {
            let predecessor = tab.cells[index]
            guard predecessor.kind == "code" else { continue }
            let cellNumber = tab.cellNumber(for: predecessor.id)

            // Any code edit, failed evaluation, or dirty snapshot before the
            // text block can invalidate values from the runtime. Keep them
            // visible for the picker, but label every result stale.
            if predecessor.dirty || !predecessor.ok {
                hasStalePredecessor = true
            }
            let hasDraft = drafts.keys.contains {
                $0.tab == tab.id && $0.cell == predecessor.id
            }
            if hasDraft { hasStalePredecessor = true }

            // The bridge uses module_cell for notebook assignments. Imports,
            // reads, synthetic temporaries, and unknown roles are not user
            // bindings and must not leak into interpolation suggestions.
            for local in predecessor.locals where local.role == "module_cell" && !local.name.isEmpty {
                let value: String
                let localIsStale: Bool
                if local.initialized {
                    value = local.text_value ?? local.value
                    localIsStale = hasStalePredecessor
                } else {
                    value = local.text_value ?? "<unavailable>"
                    localIsStale = true
                }
                variables[local.name] = NotebookTextVariable(
                    name: local.name,
                    value: value,
                    cellID: predecessor.id,
                    stale: localIsStale,
                    cellNumber: cellNumber
                )
            }
        }

        return variables.values.sorted { $0.name < $1.name }
            .map { variable in
                guard hasStalePredecessor, !variable.stale else { return variable }
                return NotebookTextVariable(name: variable.name,
                                            value: variable.value,
                                            cellID: variable.cellID,
                                            stale: true,
                                            cellNumber: variable.cellNumber)
            }
    }

    func figureIsStale(for cell: NotebookCell, in tab: NotebookTab) -> Bool {
        guard !tab.environment_stale,
              let index = tab.cells.firstIndex(where: { $0.id == cell.id }) else { return true }
        // Until the edited source is compiled, the UI has no new dependency
        // graph. Conservatively stale retained figures after any code edit or
        // failure at/before their cell, just like text interpolation values.
        return tab.cells.prefix(index + 1).contains { predecessor in
            predecessor.kind == "code" &&
                (predecessor.dirty || !predecessor.ok ||
                 drafts[SourceKey(tab: tab.id, cell: predecessor.id)] != nil)
        }
    }

    func formatting(for cell: NotebookCell, in tab: NotebookTab) -> String {
        drafts[SourceKey(tab: tab.id, cell: cell.id)]?.formatting ?? cell.formatting
    }
    private func sameFormatting(_ left: String, _ right: String) -> Bool {
        func normalized(_ value: String) -> Data? {
            let plain = "{\"version\":1,\"runs\":[]}"
            guard let object = try? JSONSerialization.jsonObject(with: Data((value.isEmpty ? plain : value).utf8)) else { return nil }
            return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        }
        return left == right || (normalized(left) != nil && normalized(left) == normalized(right))
    }
    private func pauseForCodeDrafts() {
        worker.setPaused(drafts.values.contains { $0.formatting == nil }, document: documentIdentity)
    }
    func editSource(_ source: String, cell: NotebookCell, tab: NotebookTab) {
        guard canEdit else { return }
        updateBookmarks(source: source, oldSource: self.source(for: cell, in: tab), cell: tab.kind == "module" ? "" : cell.id, tab: tab.id)
        let key = SourceKey(tab: tab.id, cell: cell.id)
        // During execution the next host snapshot contains the submitted
        // buffer, not necessarily the snapshot currently displayed. Reverting
        // to that older displayed text is still a NEW edit that must survive.
        if !executingWorker && !remote.busy && source == cell.source { drafts.removeValue(forKey: key) }
        else { drafts[key] = SourceDraft(source: source, formatting: nil) }
        draftVersion &+= 1
        if searchVisible { search.schedule(scopedSearchFields()) }
        pauseForCodeDrafts()
        onChange?()
        remote.edited()
    }
    func editRichText(_ source: String, formatting: String, cell: NotebookCell, tab: NotebookTab) {
        guard canEdit, cell.kind == "text" else { return }
        let key = SourceKey(tab: tab.id, cell: cell.id)
        if !executingWorker && !remote.busy && source == cell.source && sameFormatting(formatting, cell.formatting) { drafts.removeValue(forKey: key) }
        else { drafts[key] = SourceDraft(source: source, formatting: formatting) }
        draftVersion &+= 1
        if searchVisible { search.schedule(scopedSearchFields()) }
        // Inert text edits must not suspend live code watchers.
        pauseForCodeDrafts()
        onChange?()
        remote.edited()
    }
    func reportEditorError(_ message: String?, cell: NotebookCell, tab: NotebookTab, document: UUID) {
        guard document == documentIdentity,
              snapshot?.tabs.first(where: { $0.id == tab.id })?.cells.contains(where: { $0.id == cell.id }) == true else { return }
        let key = SourceKey(tab: tab.id, cell: cell.id)
        guard editorFailures[key] != message else { return }
        editorFailures[key] = message
        draftVersion &+= 1
        onChange?()
    }
    func selectTab(_ tab: NotebookTab, completion: (() -> Void)? = nil) {
        guard canNavigate, let tab = snapshot?.tabs.first(where: { $0.id == tab.id }) else { return }
        if activeTab?.id == tab.id, activeBoard == nil, bookPage == nil {
            completion?()
            return
        }
        searchInspectionBoard = nil
        navigationRevision &+= 1
        let revision = navigationRevision
        let document = documentIdentity
        selectedTabID = tab.id
        selectedCellID = tab.selected_cell.isEmpty ? tab.cells.first?.id ?? "" : tab.selected_cell
        selectedBoardID = nil
        bookPage = nil
        updateBoardWindowSheet()
        // The serial owner also remembers selection for future saves. This is
        // queued behind an active run without blocking local navigation or
        // submitting drafts; the next real command still submits all drafts.
        worker.select(tab: tab.id, document: document) { [weak self] failure in
            guard let self, self.documentIdentity == document,
                  self.navigationRevision == revision, let failure else { return }
            self.error = failure
        }
        completion?()
    }
    @discardableResult
    func revealSearchMatch(_ match: NotebookSearchMatch, focus: Bool = true) -> Bool {
        guard let field = search.fields[match.fieldKey], field.origin.documentId == documentIdentity.uuidString,
              let current = searchFields().first(where: { $0.key == field.key }),
              current.text.utf16.elementsEqual(field.text.utf16),
              match.rangeUtf16.start >= 0, match.rangeUtf16.end >= match.rangeUtf16.start,
              match.rangeUtf16.end <= current.text.utf16.count else {
            search.error = "Match changed. Refresh search."; return false
        }
        if boardEditorOpen && !(field.origin.kind == "board" && field.origin.ownerId == searchBoardDraft?.id) {
            search.error = "Finish or cancel Board Designer before opening another page."; return false
        }
        navigationRevision &+= 1
        let origin = field.origin
        if origin.kind == "board" {
            guard let board = (searchBoardDraft?.id == origin.ownerId ? searchBoardDraft : snapshot?.boards?.first { $0.id == origin.ownerId }) else { return false }
            if !boardEditorOpen {
                if let tab = controller(for: board) {
                    selectedTabID = tab.id; selectedBoardsBySheet[tab.id] = board.id
                    if boardWindowSheetID != nil { boardWindowSheetID = tab.id }
                }
                bookPage = nil; selectedBoardID = boardWindowSheetID == nil ? board.id : nil
                searchInspectionBoard = board.id
            }
        } else {
            guard let tab = snapshot?.tabs.first(where: { $0.id == origin.ownerId }),
                  let cell = tab.cells.first(where: { $0.id == origin.cellId }) else { return false }
            selectedTabID = tab.id; selectedBoardID = nil; bookPage = nil; selectedCellID = cell.id
            let selection = field.representation == "source" ? NotebookSourceSelection(source: field.text, characters: match.rangeUtf16.nsRange, focus: focus) : nil
            cellNavigation = NotebookCellNavigation(location: .init(tab: tab.id, cell: cell.id), selection: selection)
        }
        searchNavigation = .init(origin: origin, text: field.text, representation: field.representation, range: match.rangeUtf16, focus: focus)
        if focus && !boardEditorOpen { requestSearchWindow?(origin.kind == "board" && boardWindowSheetID != nil) }
        return true
    }
    func advanceSearch(_ direction: Int, focus: Bool = true) {
        guard !boardEditorOpen, !search.busy, !search.replacing, !search.matches.isEmpty else { return }
        search.step(direction)
        _ = revealSearchMatch(search.matches[search.selected], focus: focus)
    }
    func newProject() { requestNew?() }
    func openProject() { requestOpen?() }
    func clearError() { error = nil }

    private func clearExecutionErrors(in tabs: Set<String>) {
        pendingExecutionDiagnostics.formUnion(tabs)
        if let snapshot { self.snapshot = withoutPendingExecutionErrors(snapshot) }
    }

    private func acknowledgeWorkerGrants(_ grants: [String], in tabs: Set<String>) {
        objectWillChange.send()
        for tab in tabs { diagnosticGrants[tab] = grants }
    }

    func grantUpdateRequiresRerun(for message: String, in tab: NotebookTab) -> Bool {
        let required = notebookRequiredGrants(for: message)
        guard !required.isEmpty, let grants = diagnosticGrants[tab.id] else { return false }
        return (try? missingWorkerGrants(required, from: grants).isEmpty) == true
    }

    private func withoutPendingExecutionErrors(_ snapshot: NotebookSnapshot) -> NotebookSnapshot {
        var state = snapshot
        for index in state.tabs.indices where pendingExecutionDiagnostics.contains(state.tabs[index].id) {
            state.tabs[index].environment_error = ""
            state.tabs[index].module_errors = []
            for cell in state.tabs[index].cells.indices {
                state.tabs[index].cells[cell].error = ""
                state.tabs[index].cells[cell].diagnostics = []
                state.tabs[index].cells[cell].error_ranges = []
            }
        }
        return state
    }

    private func accept(_ state: NotebookSnapshot, freshResultsFor: Set<String> = [], replaceBookmarks: Bool = false) {
        let oldTab = activeTab?.id
        // Source saves and remote polling may still carry the previous run's
        // diagnostics. Only a fresh execution result can publish errors again.
        pendingExecutionDiagnostics.subtract(freshResultsFor)
        for tab in freshResultsFor { diagnosticGrants.removeValue(forKey: tab) }
        pendingExecutionDiagnostics.formIntersection(state.tabs.map(\.id))
        let state = withoutPendingExecutionErrors(state)
        snapshot = state
        packageRuntime.reconcile(state.boards ?? [])
        for tab in state.tabs where freshResultsFor.contains(tab.id) {
            if let telemetry = tab.telemetry, telemetry.sampled_ms > 0 { runtimeTelemetry[tab.id] = telemetry; runtimeSampleDates[tab.id] = Date() }
        }
        if !freshResultsFor.isEmpty && !remote.isSelected { workerLastContact = Date() }
        runHistory.policy = effectiveResourcePolicy
        remote.resourcePolicy = appResourcePolicy
        remote.bookResourcePolicy = bookResourcePolicy
        reconcileResults(state, freshTabs: freshResultsFor)
        for tab in state.tabs where freshResultsFor.contains(tab.id) {
            for cell in tab.cells { audioSession.apply(cell.audio_controls ?? [], tab: tab.id) }
        }
        if let selectedTabID, !state.tabs.contains(where: { $0.id == selectedTabID }) { self.selectedTabID = nil }
        reconcilePeriodic()
        schedulePeriodic()
        let liveKeys = Set(state.tabs.flatMap { tab in
            tab.cells.map { SourceKey(tab: tab.id, cell: $0.id) }
        })
        let liveTabs = Set(state.tabs.map(\.id))
        liveUpdateSignals = liveUpdateSignals.filter { key, _ in
            liveTabs.contains(key.tab) && (key.cell.map { liveKeys.contains(SourceKey(tab: key.tab, cell: $0)) } ?? true)
        }
        // A successful deletion has already consumed the submitted draft.
        // Keeping it would make every subsequent Save target a stale CellId.
        drafts = drafts.filter { liveKeys.contains($0.key) }
        editorFailures = editorFailures.filter { liveKeys.contains($0.key) }
        for tab in state.tabs {
            for cell in tab.cells {
                let key = SourceKey(tab: tab.id, cell: cell.id)
                if let draft = drafts[key], draft.source == cell.source,
                   draft.formatting.map({ sameFormatting($0, cell.formatting) }) ?? true {
                    drafts.removeValue(forKey: key)
                }
            }
        }
        if oldTab != activeTab?.id || !(activeTab?.cells.contains { $0.id == selectedCellID } ?? false) {
            selectedCellID = activeTab?.selected_cell ?? activeTab?.cells.first?.id ?? ""
        }
        updateBoardWindowSheet()
        reconcileBookmarks(replace: replaceBookmarks)
        onChange?()
    }

    func open(url: URL, create: Bool = false, completion: ((Bool) -> Void)? = nil) {
        guard !busy, !dependencyOperationActive, !importingBookFiles else { completion?(false); return }
        periodicTimer?.invalidate(); periodicTimer = nil
        for key in periodicStates.keys { periodicStates[key]?.pause() }
        busy = true
        error = nil
        let identity = UUID()
        opening = NotebookOpeningState(id: identity, name: url.deletingPathExtension().lastPathComponent,
                                       creating: create, started: Date())
        lastOpenMetrics = nil
        worker.open(path: url.path, create: create, title: url.deletingPathExtension().lastPathComponent, document: identity,
                    progress: { [weak self] stage in
            guard self?.opening?.id == identity else { return }
            self?.opening?.stage = stage
        }) { [weak self] state, error, metrics in
            guard let self else { return }
            if state != nil { self.opening?.stage = .presenting }
            let presentingStarted = ProcessInfo.processInfo.systemUptime
            if let state {
                self.packageRuntime.stopAll()
                self.nativeTrusted = false
                self.livePollGeneration &+= 1
                self.liveCells = [:]
                self.liveUpdateSignals = [:]
                self.executingCells = [:]; self.cellNavigation = nil; self.selectedTabID = nil
                self.drafts.removeAll()
                self.retainedResults = [:]; self.suppressedResults = []; self.observedResetEpochs = []
                self.remoteResultRuns = [:]; self.invalidatedResults = []
                self.pendingExecutionDiagnostics = []
                self.diagnosticGrants = [:]
                self.editorFailures.removeAll()
                self.audioSession.close()
                self.resourceUsage.open(project: state.path)
                self.runHistory.open(project: state.path); self.pendingRunHistory = [:]; self.workerLastContact = nil; self.runtimeTelemetry = [:]; self.runtimeSampleDates = [:]
                self.documentIdentity = identity
                self.pendingImageSelections = [:]
                self.showPermissionReview = false
                self.selectedBoardID = nil
                self.boardWindowSheetID = nil
                self.selectedBoardsBySheet = [:]
                self.bookPage = nil
                self.markdownDrafts = [:]
                self.markdownPaths = []
                self.periodicStates = [:]
                self.actionSignatures = [:]; self.componentUpdatedAt = [:]; self.executingTargetID = nil; self.executionStarted = nil
                self.periodicBoardVisible = nil
                self.accept(state)
                self.refreshComponentPackages()
                self.scheduleWatchPolling()
                if self.packageBoardDepth == 0 { self.remote.open(url) }
                do { self.markdownPaths = try self.bookFiles?.markdownFiles() ?? [] }
                catch { /* Leave notebooks with an unavailable docs directory openable. */ }
                if self.packageBoardDepth == 0 {
                    self.library.recordOpened(url)
                    NSDocumentController.shared.noteNewRecentDocumentURL(url)
                }
            }
            self.error = error
            var report = metrics
            report.milliseconds[NotebookOpeningStage.presenting.rawValue] = (ProcessInfo.processInfo.systemUptime - presentingStarted) * 1000
            self.lastOpenMetrics = report
            self.opening = nil
            self.busy = false
            if state != nil { self.checkPermissionHandoff() }
            self.onChange?()
            completion?(state != nil)
        }
    }

    private func authorizeExecution() -> Bool {
        if snapshot?.dependencies?.contains(where: { $0.native == true }) == true && !nativeTrusted {
            guard isolatedExecution else {
                error = "This project uses native packages. Open with isolated worker execution to enable Stop and Force Stop."
                return false
            }
            if CommandLine.arguments.contains("--trust-native") {
                nativeTrusted = true // explicit automated-test/launcher authorization
            } else {
                let alert = NSAlert()
                alert.messageText = "Trust this notebook's native packages?"
                alert.informativeText = "Run will load the prepared native libraries listed by this project and allow file reads. Native code has the same access as the app. Only continue if you trust these packages. Opening a notebook never loads them."
                alert.addButton(withTitle: "Trust and Run")
                alert.addButton(withTitle: "Cancel")
                guard alert.runModal() == .alertFirstButtonReturn else { return false }
                nativeTrusted = true
            }
        }
        return true
    }

    func perform(_ action: String, tab: NotebookTab? = nil, cell: NotebookCell? = nil,
                 text: String = "", commandCellID: String? = nil, completion: ((Bool) -> Void)? = nil) {
        guard !dependencyOperationActive || ["restart_worker", "worker_environment", "worker_grants", "book_worker_grants"].contains(action) else { completion?(false); return }
        guard !busy, snapshot != nil else { completion?(false); return }
        if action == "image_select" {
            guard let target = tab ?? activeTab, let channel = commandCellID ?? cell?.id, let index = Int(text) else {
                error = "Choose an image channel and a valid image index."; completion?(false); return
            }
            selectImage(index, channel: channel, tab: target, completion: completion)
            return
        }
        do {
            if action == "save", tab == nil, case .markdown(let path) = bookPage {
                try saveMarkdown([path])
                error = nil
                completion?(true)
                return
            }
        } catch { self.error = error.localizedDescription; completion?(false); return }
        guard editorFailures.isEmpty else {
            let message = editorFailures.sorted { ($0.key.tab, $0.key.cell) < ($1.key.tab, $1.key.cell) }.first!.value
            error = "A text block has an unsaved editor buffer: \(message) Undo or correct that edit before saving or changing tabs."
            completion?(false)
            return
        }
        if action == "save_all" {
            do { try saveMarkdown(markdownDrafts.keys.sorted()) }
            catch { self.error = error.localizedDescription; completion?(false); return }
        }
        let target = tab ?? activeTab
        let targetCell = cell ?? (action == "select" || target?.id != activeTab?.id ? nil : selectedCell)
        if remote.isSelected {
            if ["run", "run_all", "restart_worker"].contains(action) {
                guard let target, target.kind == "sheet" else { error = "Remote execution requires a sheet."; completion?(false); return }
                let sheet = String(target.id.dropFirst(6))
                if action == "restart_worker" { remote.restart(sheet: sheet) { completion?($0) } }
                else {
                    let id = action == "run_all" ? target.cells.first(where: { $0.kind == "code" })?.id : (commandCellID ?? targetCell?.id)
                    guard let id else { error = "This sheet has no code cell."; completion?(false); return }
                    error = nil
                    beginRunHistory(tab: target, cell: action == "run_all" ? nil : id, action: action)
                    remote.run(sheet: sheet, cell: id, all: action == "run_all") { completion?($0) }
                }
                return
            }
            if action == "periodic_dispose" {
                guard let component = commandCellID else { error = "Choose an action or service."; completion?(false); return }
                remote.restartInvocation(board: text, component: component) { completion?($0) }; return
            }
            if action == "set_cell_inputs" {
                guard let target, target.kind == "sheet", let targetCell else { error = "Choose a sheet cell."; completion?(false); return }
                do {
                    let values = try JSONDecoder().decode([String: String].self, from: Data(text.utf8))
                    remote.setCellInputs(sheet: String(target.id.dropFirst(6)), cell: targetCell.id, values: values) { completion?($0) }
                } catch { self.error = error.localizedDescription; completion?(false) }
                return
            }
            if ["set_input", "set_inputs"].contains(action) {
                guard authorizeExecution() else { completion?(false); return }
                do {
                    let values = action == "set_input" ? [commandCellID ?? targetCell?.id ?? "": text] : try JSONDecoder().decode([String: String].self, from: Data(text.utf8))
                    remote.setCellInputs(sheet: "", cell: "project", values: values) { completion?($0) }
                } catch { self.error = error.localizedDescription; completion?(false) }
                return
            }
            if ["action_run", "periodic_run"].contains(action) {
                guard authorizeExecution(), let component = commandCellID else { completion?(false); return }
                remote.invoke(board: text, component: component, operation: action == "periodic_run" ? "once" : nil) { completion?($0) }; return
            }
            if action == "apply" || action == "periodic_tick" {
                error = action == "apply" ? "Sync modules and restart the server worker to apply a new environment." : "Server schedules belong to the agent. Use Start or Run Once."
                completion?(false); return
            }
        }
        let replacedSource: SourceKey?
        if action == "source", let target, let targetCell {
            replacedSource = SourceKey(tab: target.id, cell: targetCell.id)
        } else { replacedSource = nil }
        let edits = drafts.filter { $0.key != replacedSource }.map { SourceEdit(key: $0.key, draft: $0.value) }.sorted {
            ($0.key.tab, $0.key.cell) < ($1.key.tab, $1.key.cell)
        }
        let explicitExecution = ["run", "run_all", "apply", "action_run", "periodic_run", "periodic_tick", "watch_run"].contains(action)
        let executes = explicitExecution || (isolatedExecution && ["set_input", "set_inputs", "set_cell_inputs"].contains(action))
        if executes && !remote.isSelected && !checkResourceExecution() { completion?(false); return }
        if explicitExecution && !authorizeExecution() { completion?(false); return }
        let actionComponent = action == "action_run" ? snapshot?.boards?.first { $0.id == text }?.allComponents.first { $0.id == commandCellID } : nil
        let actionSignature = actionComponent.map { component in
            component.actionSignature(inputs: snapshot?.inputs ?? [], moduleSource: snapshot?.tabs.first { $0.id == "module:" + (component.module_id ?? "") }?.cells.map(\.source).joined(separator: "\n") ?? "")
        }
        if ["run", "run_all", "apply"].contains(action), let target {
            beginRunHistory(tab: target, cell: action == "run" ? (commandCellID ?? targetCell?.id) : nil, action: action)
        }
        busy = true
        error = nil
        if executes && !["action_run", "periodic_run", "periodic_tick"].contains(action) {
            let tabs = ["set_input", "set_inputs", "set_cell_inputs"].contains(action)
                ? Set(snapshot?.tabs.filter { $0.kind == "sheet" }.map(\.id) ?? [])
                : Set([target?.id].compactMap { $0 })
            clearExecutionErrors(in: tabs)
        }
        let navigation = navigationRevision
        if executes {
            executingTargetID = action == "action_run" || action.hasPrefix("periodic_") ? text + ":" + (commandCellID ?? "") : target?.id
            executionStarted = Date()
        }
        liveTab = action == "action_run" || action.hasPrefix("periodic_") ? "" : target?.id ?? ""
        trackExecution(isolatedExecution && executes)
        let submittedBookmarks = bookmarks
        worker.execute(edits: edits, document: documentIdentity, action: action, tab: target?.id ?? "",
                       cell: commandCellID ?? targetCell?.id ?? "", text: text,
                       bookmarks: bookmarkPayload,
                       trustNative: executes && nativeTrusted) { [weak self] state, error in
            guard let self else { return }
            self.busy = false
            self.pollLive()
            if self.remote.isSelected { self.remoteChanged() } else { self.trackExecution(false) }
            let previousState = self.snapshot
            if action == "set_cell_id", let target, let targetCell, let state,
               let renamed = state.tabs.first(where: { $0.id == target.id })?.cells,
               !renamed.contains(where: { $0.id == targetCell.id }), renamed.contains(where: { $0.id == text }) {
                let old = SourceKey(tab: target.id, cell: targetCell.id), new = SourceKey(tab: target.id, cell: text)
                self.drafts[new] = self.drafts.removeValue(forKey: old)
                self.retainedResults[new] = self.retainedResults.removeValue(forKey: old)
                if self.suppressedResults.remove(old) != nil { self.suppressedResults.insert(new) }
                if self.invalidatedResults.remove(old) != nil { self.invalidatedResults.insert(new) }
                self.componentUpdatedAt[target.id + ":" + text] = self.componentUpdatedAt.removeValue(forKey: target.id + ":" + targetCell.id)
                if self.selectedCellID == targetCell.id { self.selectedCellID = text }
            }
            if error == nil && ["restart_worker", "worker_grants", "worker_environment", "check_module"].contains(action), let target { self.discardResults(in: target.id) }
            if error == nil && action == "book_worker_grants" {
                for tab in self.snapshot?.tabs ?? [] where tab.kind == "sheet" { self.discardResults(in: tab.id) }
            }
            if state != nil && navigation == self.navigationRevision && ["select", "new_sheet", "new_named_sheet", "new_module"].contains(action) {
                self.selectedTabID = nil
                if error == nil { self.bookPage = nil }
                if action != "select" { self.selectedBoardID = nil }
            }
            if action == "delete_sheet", let target, let state, !state.tabs.contains(where: { $0.id == target.id }) {
                self.discardResults(in: target.id)
                for board in previousState?.boards ?? [] where "sheet:" + board.sheet == target.id {
                    for service in board.services { self.periodicStates[board.id + ":" + service.id]?.pause() }
                }
            }
            if let state {
                if error == nil, let replacedSource { self.drafts.removeValue(forKey: replacedSource) }
                let fresh: Set<String> = !executes ? [] : ["set_input", "set_inputs", "set_cell_inputs"].contains(action)
                    ? Set(state.tabs.map(\.id)) : Set([target?.id].compactMap { $0 })
                self.accept(state, freshResultsFor: fresh)
                if error == nil && ["save", "save_all"].contains(action) {
                    self.savedBookmarks = submittedBookmarks
                    if self.legacyBookmarksPending {
                        UserDefaults.standard.removeObject(forKey: self.bookmarkStorageKey)
                        self.legacyBookmarksPending = false
                    }
                }
            }
            if ["run", "run_all", "apply"].contains(action), let target, let state = state ?? self.snapshot {
                self.finishRunHistory(tab: target.id, state: state, failure: error)
            }
            if executes {
                if let target, let current = self.snapshot?.tabs.first(where: { $0.id == target.id }) {
                    for cell in current.cells where cell.ok && !cell.dirty {
                        let old = previousState?.tabs.first { $0.id == current.id }?.cells.first { $0.id == cell.id }
                        if action == "run_all" || (action == "run" && cell.id == (commandCellID ?? targetCell?.id)) || old?.dirty == true || old?.result != cell.result {
                            self.componentUpdatedAt[current.id + ":" + cell.id] = Date()
                        }
                    }
                }
                if let id = self.executingTargetID {
                    self.componentUpdatedAt[id] = Date()
                    if let actionSignature { self.actionSignatures[id] = actionSignature }
                }
                self.executingTargetID = nil
            }
            if error == nil {
                // An asynchronous decode started by the last timer tick may
                // finish after the committed snapshot. It must not resurrect
                // transient panels over that snapshot.
                self.livePollGeneration &+= 1
                self.liveCells = [:]
            }
            if ["add_cell", "add_text", "delete_cell", "move_up", "move_down"].contains(action) {
                self.selectedCellID = self.activeTab?.selected_cell ?? ""
            }
            self.error = self.resourceStopReason ?? error
            self.pauseForCodeDrafts()
            self.onChange?()
            if self.remote.isSelected { self.remote.edited() }
            completion?(error == nil)
        }
    }

    func cellIDValidationError(_ text: String, cell: NotebookCell) -> String? {
        guard !text.isEmpty, text.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }),
              let id = UInt64(text), id > 0, id < UInt64.max else {
            return "Hard ID must be an integer from 1 to 18446744073709551614."
        }
        if snapshot?.tabs.flatMap(\.cells).contains(where: { $0.id != cell.id && UInt64($0.id) == id }) == true {
            return "Hard ID is already used by another cell."
        }
        return nil
    }

    func setCellID(_ text: String, cell: NotebookCell, tab: NotebookTab, completion: @escaping (Bool) -> Void) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let message = cellIDValidationError(value, cell: cell) {
            error = message; completion(false); return
        }
        perform("set_cell_id", tab: tab, cell: cell, text: String(UInt64(value)!), completion: completion)
    }

    func shutdown(completion: @escaping () -> Void) {
        audioSession.close()
        remote.detach()
        closeCompletions.append(completion)
        guard !closing else { return }
        closing = true
        pendingImageSelections = [:]
        packageRuntime.stopAll()
        boardWindowSheetID = nil
        periodicBoardVisible = nil
        watchTimer?.invalidate(); watchTimer = nil
        periodicTimer?.invalidate(); periodicTimer = nil
        for key in periodicStates.keys { periodicStates[key]?.pause() }
        self.livePollGeneration &+= 1
        busy = true
        worker.close { [weak self] in
            guard let self else { return }
            self.closing = false
            self.busy = false
            let completions = self.closeCompletions
            self.closeCompletions.removeAll()
            completions.forEach { $0() }
        }
    }
}

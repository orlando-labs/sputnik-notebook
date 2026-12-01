import AppKit
import SwiftUI

struct NotebookMetricView: View {
    @ObservedObject var model: NotebookModel
    let component: NotebookBoardComponent, tab: NotebookTab, cell: NotebookCell
    private var value: NotebookMetricValue {
        let local = cell.locals.first { $0.name == component.binding && $0.role == "module_cell" && $0.initialized }
        return .make((component.binding ?? "").isEmpty ? (cell.ok ? cell.result : nil) : local.map { $0.text_value ?? $0.value }, settings: component.settings)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(value.text).font(.system(size: 30, weight: .semibold, design: .rounded)).textSelection(.enabled)
            if let target = component.settings.target {
                Text("Target: \(NotebookMetricValue.make(String(target), settings: component.settings).text)").font(.caption)
            }
            if let number = value.number, let baseline = component.settings.baseline {
                let delta = number - baseline
                if delta.isFinite {
                    let better = component.settings.improvement == "lower" ? delta < 0 : delta > 0
                    Label("Δ \(delta >= 0 ? "+" : "")\(NotebookMetricValue.make(String(delta), settings: component.settings).text)", systemImage: delta >= 0 ? "arrow.up" : "arrow.down")
                        .font(.callout).foregroundStyle(component.settings.improvement == "neutral" ? NotebookPalette.muted : better ? NotebookPalette.success : NotebookPalette.error)
                }
            }
            if model.figureIsStale(for: cell, in: tab) { Label("Previous value · stale", systemImage: "clock").font(.caption).foregroundStyle(NotebookPalette.sputnik) }
            if let date = model.componentUpdatedAt[tab.id + ":" + cell.id] { Text("Updated \(date.formatted(date: .omitted, time: .standard))").font(.caption2).foregroundStyle(NotebookPalette.muted) }
        }
    }
}

struct NotebookTargetStatus {
    var title: String, detail: String, symbol: String
    var failed = false
    var stale = false
}
struct NotebookStatusView: View {
    @ObservedObject var model: NotebookModel
    let board: NotebookBoard, component: NotebookBoardComponent, tab: NotebookTab
    var body: some View {
        NotebookLiveContent(updates: model.liveUpdates(in: tab, kind: .runtime)) { display }
    }
    @ViewBuilder private var display: some View {
        let state = model.targetStatus(board: board, component: component, tab: tab)
        VStack(alignment: .leading, spacing: 8) {
            Label(state.title, systemImage: state.symbol).font(.headline)
                .foregroundStyle(state.failed ? NotebookPalette.error : state.stale ? NotebookPalette.sputnik : NotebookPalette.ink)
            if !state.detail.isEmpty { Text(state.detail).font(.callout).textSelection(.enabled) }
            if component.settings.target_kind != "runtime" { Button("Open source") {
                if ["service", "action"].contains(component.settings.target_kind ?? ""),
                   let source = board.allComponents.first(where: { $0.id == component.settings.target_component }),
                   let module = model.snapshot?.tabs.first(where: { $0.id == "module:" + (source.module_id ?? "") }) { model.selectTab(module) }
                else { model.selectTab(tab); if let id = component.cell { model.selectedCellID = id } }
            }.controlSize(.small).disabled(model.busy) }
        }
    }
}

struct NotebookLogEntry: Identifiable {
    let id: Int, stream: String
    var text: String
    let file: String?, line: Int?
    static func capture(_ output: [NotebookOutput]) -> [Self] {
        var result: [Self] = []
        for (index, event) in output.enumerated() {
            if let last = result.last, last.stream == event.stream && last.file == event.source_file && last.line == event.source_line && last.text.utf8.count + event.text.utf8.count <= 65536 {
                result[result.count - 1].text += event.text
            } else { result.append(.init(id: index, stream: event.stream, text: event.text, file: event.source_file, line: event.source_line)) }
        }
        return result
    }
}
struct NotebookLogView: View {
    @ObservedObject var model: NotebookModel
    let tab: NotebookTab
    let cell: NotebookCell
    var stale = false
    var height: CGFloat? = nil
    var sourceLabel = "Cell"
    var output: [NotebookOutput]? = nil
    var running = false
    @State private var query = ""
    @State private var stream = "all"
    @State private var combined = false
    private var events: [NotebookLogEntry] {
        NotebookLogEntry.capture(output ?? cell.output).filter { (stream == "all" || $0.stream == stream) && (query.isEmpty || $0.text.localizedCaseInsensitiveContains(query)) }
    }
    private var exported: String { events.map { "[\($0.stream)] \($0.text)" }.joined() + (cell.error.isEmpty ? "" : "\n[diagnostic] " + cell.error) }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("Find in output…", text: $query).textFieldStyle(.roundedBorder)
                Picker("Stream", selection: $stream) { Text("All").tag("all"); Text("stdout").tag("stdout"); Text("stderr").tag("stderr") }.labelsHidden().frame(width: 100)
                Button(combined ? "Separate events" : "View as text") { combined.toggle() }.buttonStyle(.plain).font(.caption2).foregroundStyle(NotebookPalette.muted)
                NotebookObjectMenu(title: "Log actions") {
                    Button("Copy filtered output") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(exported, forType: .string) }
                    Button("Save output…") { let panel = NSSavePanel(); panel.nameFieldStringValue = "output.log"; if panel.runModal() == .OK, let url = panel.url { try? exported.write(to: url, atomically: true, encoding: .utf8) } }
                }
            }
            if combined {
                NotebookResultText(text: NotebookOutput.displayText(events.map(\.text).joined()), matches: [], selectedMatch: 0, accessibilityLabel: "Combined cell output")
                    .frame(height: height ?? 200)
            } else {
              ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(events.prefix(4096)) { event in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text("\(event.id + 1) · \(event.stream)").font(.caption2).foregroundStyle(NotebookPalette.muted)
                                Spacer(minLength: 12)
                                NotebookOutputSourceLink(model: model, output: NotebookOutput(stream: event.stream, text: event.text, source_file: event.file, source_line: event.line), tab: tab)
                            }
                            Text(NotebookOutput.displayText(String(event.text.prefix(65536)))).font(.system(.caption, design: .monospaced)).foregroundStyle(event.stream == "stderr" ? NotebookPalette.error : NotebookPalette.ink).textSelection(.enabled)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if !cell.error.isEmpty && (query.isEmpty || cell.error.localizedCaseInsensitiveContains(query)) { Text(cell.error).font(.system(.caption, design: .monospaced)).foregroundStyle(NotebookPalette.error).textSelection(.enabled) }
                    if events.isEmpty && cell.error.isEmpty { Text("No matching output").foregroundStyle(NotebookPalette.muted) }
                }
              }.frame(height: height ?? 200)
            }
            Text((running ? "Live output · " : stale ? "Previous output · stale · " : "Committed output · ") + "\(events.count) events" + (events.count > 4096 ? " · display limited to 4,096" : ""))
                .font(.caption2).foregroundStyle(NotebookPalette.muted)
        }
    }
}

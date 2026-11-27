import AppKit
import SwiftUI

struct NotebookConsoleView: View {
    @ObservedObject var model: NotebookModel
    let output: [NotebookOutput]
    let tab: NotebookTab
    @State private var combined = false
    private var text: String { output.map(\.text).joined() }

    init(model: NotebookModel, output: [NotebookOutput], tab: NotebookTab, combined: Bool = false) {
        self.model = model; self.output = output; self.tab = tab
        _combined = State(initialValue: combined)
    }

    var body: some View {
        if !output.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if combined {
                  HStack(spacing: 12) {
                    Spacer()
                    Button("Separate events") { combined = false }
                        .accessibilityIdentifier("output-text-toggle")
                    Button("Copy all") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                    }.help("Copy the complete cell output")
                }
                  .buttonStyle(.plain).font(.system(size: 10)).foregroundStyle(NotebookPalette.muted)
                    let display = NotebookOutput.displayText(text)
                    NotebookResultText(text: display, matches: [], selectedMatch: 0, accessibilityLabel: "Combined cell output")
                        .frame(height: min(280, max(24, CGFloat(NotebookSourceLines(display).lines.count) * 15 + 8)))
                        .padding(10)
                        .background(NotebookPalette.slate.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
                } else {
                    ForEach(output.indices, id: \.self) { index in
                        let event = output[index]
                        let isError = event.stream.lowercased().contains("err")
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                Label(event.stream.uppercased(), systemImage: isError ? "exclamationmark.bubble" : "text.alignleft")
                                    .font(.system(size: 9, weight: .bold, design: .rounded)).tracking(0.7)
                                    .foregroundStyle(isError ? NotebookPalette.error : NotebookPalette.slate)
                                Spacer(minLength: 12)
                                NotebookOutputSourceLink(model: model, output: event, tab: tab)
                                if index == 0 {
                                    Button("View as text") { combined = true }
                                        .buttonStyle(.plain).font(.system(size: 10)).foregroundStyle(NotebookPalette.muted)
                                        .accessibilityIdentifier("output-text-toggle")
                                }
                            }
                            Text(event.displayText).font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(NotebookPalette.ink)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 10)
                        .background((isError ? NotebookPalette.error : NotebookPalette.slate).opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
    }
}

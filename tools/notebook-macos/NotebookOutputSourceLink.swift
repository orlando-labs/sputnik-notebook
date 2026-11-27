import SwiftUI

struct NotebookOutputSourceLink: View {
    @ObservedObject var model: NotebookModel
    let output: NotebookOutput
    let tab: NotebookTab

    var body: some View {
        if let target = model.outputSource(output, in: tab) {
            Button {
                model.showOutputSource(target)
            } label: {
                Text(target.label).font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(NotebookPalette.muted).lineLimit(1).truncationMode(.middle)
            }
            .buttonStyle(.plain)
            .disabled(!model.canNavigate)
            .help("Show source · " + target.label)
            .accessibilityLabel("Open source " + target.label)
            .accessibilityIdentifier("output-source-\(output.source_line ?? 0)")
        }
    }
}

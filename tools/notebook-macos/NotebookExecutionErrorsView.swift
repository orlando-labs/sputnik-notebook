import SwiftUI

struct NotebookExecutionErrorsView: View {
    @ObservedObject var model: NotebookModel
    let tab: NotebookTab
    var environmentOnly = false
    var onNavigate: () -> Void = {}

    var body: some View {
        let issues = environmentOnly && tab.environment_error.isEmpty ? [] : model.executionIssues(in: tab)
        if !issues.isEmpty {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(issues.enumerated()), id: \.offset) { index, issue in
                        card(issue, index: index)
                    }
                }
            }
            .frame(height: min(260, issues.reduce(CGFloat.zero) { height, issue in
                height + (notebookRequiredGrants(for: issue.message).isEmpty ? 90 : 125)
            }))
            .accessibilityIdentifier("execution-errors-\(tab.id)")
        }
    }

    private func card(_ issue: NotebookExecutionIssue, index: Int) -> some View {
        let tone = model.grantUpdateRequiresRerun(for: issue.message, in: tab) ? NotebookPalette.sputnik : Color.red
        return VStack(alignment: .leading, spacing: 8) {
            if issue.location != nil {
                Button {
                    model.showExecutionIssue(issue)
                    onNavigate()
                } label: { message(issue) }
                .buttonStyle(.plain)
                .disabled(!model.canNavigate)
                .help("Open the source of this error")
                .accessibilityIdentifier("execution-error-\(tab.id)-\(index)")
            } else { message(issue).textSelection(.enabled) }
            NotebookGrantRecoveryButton(model: model, tab: tab, message: issue.message, onRerun: {
                model.perform("run_all", tab: tab)
            })
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(tone.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(tone.opacity(0.25)))
        .contentShape(Rectangle())
    }

    private func message(_ issue: NotebookExecutionIssue) -> some View {
        let applied = model.grantUpdateRequiresRerun(for: issue.message, in: tab)
        return VStack(alignment: .leading, spacing: 6) {
            Label(issue.title + (applied ? " · Rerun required" : ""), systemImage: applied ? "arrow.clockwise.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(applied ? NotebookPalette.sputnik : Color.red)
            Text(issue.message).font(.system(size: 12, design: .monospaced))
                .foregroundStyle(NotebookPalette.ink).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

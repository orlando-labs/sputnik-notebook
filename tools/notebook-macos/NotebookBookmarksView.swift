import SwiftUI

struct NotebookBookmarksView: View {
    @ObservedObject var model: NotebookModel
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Bookmarks (\(model.bookmarks.count))", systemImage: "bookmark")
                    .font(.headline)
                Spacer()
                Button { model.bookmarksVisible = false } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain).accessibilityLabel("Close bookmarks")
            }
            Text("Click a code line’s gutter or press ⌘F2 to toggle. F2 / ⇧F2 navigates.")
                .font(.caption).foregroundStyle(NotebookPalette.muted)
            if model.bookmarks.isEmpty {
                Text("No bookmarks yet.").foregroundStyle(NotebookPalette.muted).padding(.vertical)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(model.bookmarks) { bookmark in
                            HStack(alignment: .top) {
                                Button {
                                    if model.revealBookmark(bookmark) { model.bookmarksVisible = false }
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(model.bookmarkLabel(bookmark)).font(.caption)
                                        Text(bookmark.text.isEmpty ? "(empty line)" : bookmark.text)
                                            .font(.system(size: 11, design: .monospaced)).lineLimit(2)
                                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                }.buttonStyle(.plain).disabled(model.bookmarkTarget(bookmark) == nil)
                                Button { model.removeBookmark(bookmark.id) } label: { Image(systemName: "minus.circle") }
                                    .buttonStyle(.plain).accessibilityLabel("Remove bookmark: \(model.bookmarkLabel(bookmark))")
                            }.padding(8)
                            Divider()
                        }
                    }
                }.frame(maxHeight: 360)
            }
            Text("Saved with the notebook · ⌘S").font(.caption2).foregroundStyle(NotebookPalette.muted)
        }
        .padding(16).frame(width: 380)
        .accessibilityIdentifier("notebook-bookmarks")
    }
}

import Foundation

struct NotebookTextReveal: Equatable {
    let id: UUID
    let text: String
    let range: NSRange
    var focus = true
}
struct NotebookSearchTableTarget: Codable, Equatable {
    var snapshot: String
    var rowID: String?
    var columnID: String
    var rowNumber: Int?
}
struct NotebookSearchTableRequest: Equatable { var id: UUID; var target: NotebookSearchTableTarget }
func notebookSearchTableVersion(columns: [String], rows: [(String, [String])]) -> String {
    var hash = Hasher(); hash.combine(columns)
    for (id, values) in rows { hash.combine(id); hash.combine(values) }
    return String(hash.finalize())
}

struct NotebookTextVariable: Identifiable, Equatable {
    let name: String
    let value: String
    let cellID: String
    let stale: Bool
    var cellNumber: String? = nil

    var id: String { name }
    var sourceLabel: String { cellNumber.map { "Cell \($0)" } ?? "Source cell" }
}

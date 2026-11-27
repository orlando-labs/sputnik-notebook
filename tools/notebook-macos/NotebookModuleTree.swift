import Foundation

struct NotebookModuleSidebarEntry: Identifiable {
    let name: String
    let path: String
    let depth: Int
    let folder: Bool
    var id: String { (folder ? "folder:" : "module:") + path }
}

func notebookModuleSidebarEntries(_ modules: [String], collapsed: Set<String> = []) -> [NotebookModuleSidebarEntry] {
    var entries: [String: NotebookModuleSidebarEntry] = [:]
    for module in modules {
        let parts = module.split(separator: ".").map(String.init)
        for index in parts.indices {
            let path = parts[...index].joined(separator: ".")
            let entry = NotebookModuleSidebarEntry(name: parts[index], path: path, depth: index, folder: index < parts.count - 1)
            entries[entry.id] = entry
            if entry.folder && collapsed.contains(path) { break }
        }
    }
    return entries.values.sorted { a, b in
        let left = a.path.split(separator: ".").map(String.init)
        let right = b.path.split(separator: ".").map(String.init)
        for index in 0..<min(left.count, right.count) where left[index] != right[index] {
            let l = left[index].lowercased(), r = right[index].lowercased()
            return l == r ? left[index] < right[index] : l < r
        }
        if left.count != right.count { return left.count < right.count }
        return a.folder && !b.folder
    }
}

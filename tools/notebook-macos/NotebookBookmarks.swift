import Foundation

struct NotebookCodeBookmark: Codable, Equatable, Identifiable {
    var id: String
    var tab: String
    var cell: String
    var line: Int
    var text: String
    var before: String
    var after: String

    // The manifest uses the same shape as the web client. Native tab prefixes
    // and synthetic module-cell IDs never leave the client adapter.
    private enum CodingKeys: String, CodingKey { case id, kind, ownerId, cellId, line, text, before, after, tab, cell }
    init(id: String, tab: String, cell: String, line: Int, text: String, before: String, after: String) {
        self.id = id; self.tab = tab; self.cell = cell; self.line = line
        self.text = text; self.before = before; self.after = after
    }
    init(from decoder: Decoder) throws {
        let value = try decoder.container(keyedBy: CodingKeys.self)
        id = try value.decode(String.self, forKey: .id)
        if let kind = try value.decodeIfPresent(String.self, forKey: .kind) {
            guard kind == "sheet" || kind == "module" else {
                throw DecodingError.dataCorruptedError(forKey: .kind, in: value, debugDescription: "Invalid bookmark target")
            }
            let owner = try value.decode(String.self, forKey: .ownerId)
            tab = kind + ":" + owner
            cell = kind == "sheet" ? try value.decode(String.self, forKey: .cellId) : ""
        } else { // One-time migration of the earlier UserDefaults representation.
            tab = try value.decode(String.self, forKey: .tab)
            cell = tab.hasPrefix("module:") ? "" : try value.decode(String.self, forKey: .cell)
        }
        line = try value.decode(Int.self, forKey: .line)
        text = try value.decode(String.self, forKey: .text)
        before = try value.decode(String.self, forKey: .before)
        after = try value.decode(String.self, forKey: .after)
        guard !id.isEmpty, (tab.hasPrefix("sheet:") && !cell.isEmpty || tab.hasPrefix("module:")),
              tab.split(separator: ":", maxSplits: 1).count == 2, line >= 0, line <= 9_007_199_254_740_991,
              [text, before, after].allSatisfy({ $0.utf16.count <= 240 }) else {
            throw DecodingError.dataCorruptedError(forKey: .line, in: value, debugDescription: "Invalid code bookmark")
        }
    }
    func encode(to encoder: Encoder) throws {
        var value = encoder.container(keyedBy: CodingKeys.self)
        let module = tab.hasPrefix("module:")
        try value.encode(id, forKey: .id)
        try value.encode(module ? "module" : "sheet", forKey: .kind)
        try value.encode(String(tab.dropFirst(module ? 7 : 6)), forKey: .ownerId)
        if !module { try value.encode(cell, forKey: .cellId) }
        try value.encode(line, forKey: .line); try value.encode(text, forKey: .text)
        try value.encode(before, forKey: .before); try value.encode(after, forKey: .after)
    }

    private static func rows(_ source: String) -> [String] {
        source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
    }
    private static func excerpt(_ text: String) -> String {
        var units = Array(text.utf16.prefix(240))
        if let last = units.last, (0xD800...0xDBFF).contains(last) { units.removeLast() }
        return String(decoding: units, as: UTF16.self)
    }
    static func at(tab: String, cell: String, source: String, line: Int, id: String = UUID().uuidString) -> Self {
        let rows = rows(source), line = min(max(0, line), rows.count - 1)
        return .init(id: id, tab: tab, cell: cell, line: line, text: excerpt(rows[line]),
                     before: line > 0 ? excerpt(rows[line - 1]) : "", after: line + 1 < rows.count ? excerpt(rows[line + 1]) : "")
    }
    func resolvedLine(in source: String) -> Int {
        let rows = Self.rows(source), expected = min(max(0, line), rows.count - 1)
        var best = expected, score = Int.min
        for index in rows.indices where Self.excerpt(rows[index]) == text {
            let before = index > 0 ? Self.excerpt(rows[index - 1]) : ""
            let after = index + 1 < rows.count ? Self.excerpt(rows[index + 1]) : ""
            let context = (before == self.before ? 1 : 0) + (after == self.after ? 1 : 0)
            let candidate = context * (rows.count + 1) - abs(index - expected)
            if candidate > score { best = index; score = candidate }
        }
        return best
    }
    func rebased(from oldSource: String?, to source: String) -> Self {
        guard let oldSource else { return .at(tab: tab, cell: cell, source: source, line: resolvedLine(in: source), id: id) }
        if oldSource == source { return self }
        let old = Self.rows(oldSource), next = Self.rows(source)
        var prefix = 0, suffix = 0
        while prefix < min(old.count, next.count), old[prefix] == next[prefix] { prefix += 1 }
        while suffix < min(old.count, next.count) - prefix, old[old.count - suffix - 1] == next[next.count - suffix - 1] { suffix += 1 }
        var line = self.line
        if line >= old.count - suffix { line += next.count - old.count }
        else if line >= prefix {
            let end = next.count - suffix
            line = min(line, max(prefix, end - 1))
            if let match = (prefix..<end).filter({ Self.excerpt(next[$0]) == text }).min(by: { abs($0 - line) < abs($1 - line) }) { line = match }
        }
        return .at(tab: tab, cell: cell, source: source, line: line, id: id)
    }
    func selection(in source: String) -> NSRange {
        let lines = NotebookSourceLines(source).lines, line = resolvedLine(in: source)
        return NSRange(location: lines[line].lowerBound, length: lines[line].count)
    }
}

import Foundation

/// One self-contained, agent-readable record per line. Quotes refer to displayed text,
/// so commenting never splits Markdown syntax, table cells or code fences.
struct ReviewComment: Codable, Equatable {
    enum Status: String, Codable { case open, resolved }
    var id = UUID().uuidString
    var status = Status.open
    var text: String
    var quote: String?
    var section: String?
    var line: Int?
    var offset: Int?
    var reply: String?

    static let prefix = "<!-- mdlight:comment "
    private static let suffix = " -->"

    func json() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let json = String(decoding: try encoder.encode(self), as: UTF8.self)
        // Keep even pasted HTML comments and Unicode line separators on one safe line.
        return json.replacingOccurrences(of: "<", with: "\\u003c")
            .replacingOccurrences(of: ">", with: "\\u003e")
            .replacingOccurrences(of: "\u{0085}", with: "\\u0085")
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }

    func markup() throws -> String { try Self.prefix + json() + Self.suffix }

    static func parse(_ line: String) -> Self? {
        guard line.hasPrefix(prefix), line.hasSuffix(suffix) else { return nil }
        let content = line.dropFirst(prefix.count).dropLast(suffix.count)
        guard let note = try? JSONDecoder().decode(Self.self, from: Data(content.utf8)),
              !note.id.isEmpty, !note.text.isEmpty else { return nil }
        return note
    }

    static func draft(selection: NSRange, preview: NSString, source: NSString,
                      blocks: [RenderedBlock], headings: [OutlineHeading]) -> Self {
        var note = Self(text: "")
        guard selection.length > 0, NSMaxRange(selection) <= preview.length else { return note }
        let quote = preview.substring(with: selection).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !quote.isEmpty else { return note }
        let start = preview.range(of: quote, options: .literal, range: selection).location
        note.quote = quote
        note.section = headings.last { $0.previewRange.location <= start }?.title
        if let block = blocks.first(where: { NSMaxRange($0.previewRange) > start }),
           block.sourceRange.location <= source.length {
            note.line = 1 + source.substring(to: block.sourceRange.location).reduce(0) { $0 + ($1.isNewline ? 1 : 0) }
            note.offset = start - block.previewRange.location
        }
        return note
    }

    /// Prefer the original block and offset. After an agent revises the file, only
    /// reattach a moved quote if there is exactly one match in the document.
    func anchor(in preview: NSString, blocks: [RenderedBlock], lineOffsets: [Int]) -> NSRange? {
        guard let quote, !quote.isEmpty else { return nil }
        let length = quote.utf16.count
        if let line, line > 0, line <= lineOffsets.count, let offset,
           let block = blocks.first(where: { $0.sourceRange.location == lineOffsets[line - 1] }),
           offset >= -block.previewRange.location, offset <= preview.length - block.previewRange.location {
            let start = block.previewRange.location + offset
            if length <= preview.length - start {
                let range = NSRange(location: start, length: length)
                if preview.substring(with: range) == quote { return range }
            }
        }
        let first = preview.range(of: quote, options: .literal)
        guard first.location != NSNotFound, first == preview.range(of: quote, options: [.literal, .backwards]) else { return nil }
        return first
    }
}

struct LocatedComment: Equatable {
    let note: ReviewComment
    let sourceRange: NSRange
    var previewRange: NSRange?
}

struct ReviewFile {
    var comments: [LocatedComment] = []
    private var unclosedFence: String?

    init() {}

    /// Also used by the headless CLI, without initializing AppKit or rendering diagrams.
    init(_ source: NSString) {
        var cursor = 0
        while cursor < source.length {
            var end = 0
            var contentsEnd = 0
            source.getLineStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: cursor, length: 0))
            let range = NSRange(location: cursor, length: contentsEnd - cursor)
            read(source.substring(with: range), at: range)
            cursor = end
        }
    }

    mutating func read(_ line: String, at range: NSRange) {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if let fence = unclosedFence {
            if Self.closesFence(trimmed, fence: fence) { unclosedFence = nil }
        } else if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
            unclosedFence = String(trimmed.prefix { $0 == trimmed.first })
        } else if let note = ReviewComment.parse(line) {
            comments.append(LocatedComment(note: note, sourceRange: range))
        }
    }

    static func closesFence(_ trimmed: String, fence: String) -> Bool {
        trimmed.hasPrefix(fence) && trimmed.dropFirst(fence.count).allSatisfy { $0 == fence.first }
    }

    enum EditError: LocalizedError {
        case unclosedBlock, changed
        var errorDescription: String? {
            switch self {
            case .unclosedBlock: return "Close the last code fence before adding a comment."
            case .changed: return "This comment changed on disk. Check the latest version before saving."
            }
        }
    }

    /// Replace a single line by ID, preserving every other byte of the user's text.
    static func edit(in source: NSString, original: ReviewComment?, updated: ReviewComment?) throws -> (NSRange, String) {
        let file = ReviewFile(source)
        if let original {
            let matches = file.comments.filter { $0.note.id == original.id }
            guard matches.count == 1, let match = matches.first, match.note == original else { throw EditError.changed }
            if let updated { return (match.sourceRange, try updated.markup()) }
            return (source.lineRange(for: match.sourceRange), "")
        }
        guard let updated else { throw EditError.changed }
        guard file.unclosedFence == nil else { throw EditError.unclosedBlock }
        let newline = source.range(of: "\r\n").location == NSNotFound ? "\n" : "\r\n"
        let lastIsComment = file.comments.last.map { NSMaxRange(source.lineRange(for: $0.sourceRange)) == source.length } ?? false
        var separator = source.hasSuffix(newline) || source.length == 0 ? "" : newline
        if !lastIsComment && source.length > 0 && !source.hasSuffix(newline + newline) { separator += newline }
        return (NSRange(location: source.length, length: 0), try separator + updated.markup() + newline)
    }

    static func handoff(path: String, comments: [LocatedComment]) -> String {
        var lines = ["Review the open MDLight comments in \(path).",
                     "Check each quote against the current text. Address the feedback and add a JSON \"reply\" to each record. Keep the IDs and leave resolution to me."]
        for item in comments where item.note.status == .open {
            let note = item.note
            var location = note.section ?? "Document"
            if let line = note.line { location += " · original line \(line)" }
            if note.quote != nil && item.previewRange == nil { location += " · quote changed or ambiguous" }
            lines.append("\n[\(note.id)] \(location)")
            if let quote = note.quote { lines.append("> " + quote.replacingOccurrences(of: "\n", with: "\n> ")) }
            lines.append(note.text)
            if let reply = note.reply { lines.append("Previous reply: " + reply) }
        }
        return lines.joined(separator: "\n")
    }
}

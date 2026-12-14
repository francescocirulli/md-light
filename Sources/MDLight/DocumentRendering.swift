import AppKit

struct OutlineHeading {
    let level: Int
    let title: String
    /// Character range of the heading in the rendered preview string (UTF-16).
    let previewRange: NSRange
    /// Character offset of the heading line in the source (UTF-16).
    let sourceLocation: Int
}

/// A text-bearing block with its range in the rendered preview and the
/// corresponding range in the source document.
struct RenderedBlock {
    let previewRange: NSRange
    let sourceRange: NSRange
    // Fences and tables participate in navigation but cannot be wrapped in inline markup.
    var supportsHighlight = true
}

struct DocumentRenderResult {
    let attributedString: NSAttributedString
    let headings: [OutlineHeading]
    let blocks: [RenderedBlock]
    let tasksTotal: Int
    let tasksCompleted: Int
    /// The number of non-empty records in a line-delimited JSON document.
    let recordsCount: Int?
    var comments: [LocatedComment] = []
    var pendingMermaidSources: Set<String> = []
    var hasFencedBlocks = false
}

extension OutlineHeading {
    var anchor: String {
        title.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" || $0 == "_" }
            .replacingOccurrences(of: " ", with: "-")
    }
}

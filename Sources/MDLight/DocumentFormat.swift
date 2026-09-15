import Foundation

enum DocumentFormat: Equatable {
    case markdown
    case json
    case jsonLines

    static let markdownExtensions = ["md", "markdown", "mdown", "mkd"]
    static let jsonExtensions = ["json"]
    static let jsonLinesExtensions = ["jsonl", "ndjson"]
    static let supportedExtensions = Set(markdownExtensions + jsonExtensions + jsonLinesExtensions)

    static func format(for url: URL?) -> DocumentFormat {
        guard let ext = url?.pathExtension.lowercased() else { return .markdown }
        if jsonExtensions.contains(ext) {
            return .json
        }
        if jsonLinesExtensions.contains(ext) {
            return .jsonLines
        }
        return .markdown
    }

    var preferredFilenameExtension: String {
        switch self {
        case .markdown:
            return "md"
        case .json:
            return "json"
        case .jsonLines:
            return "jsonl"
        }
    }
}

import Foundation

enum DocumentRenderer {
    static func render(
        _ source: String,
        format: DocumentFormat,
        settings: ReadingSettings,
        baseURL: URL? = nil
    ) -> DocumentRenderResult {
        switch format {
        case .markdown:
            return MarkdownRenderer.renderDocument(source, settings: settings, baseURL: baseURL)
        case .json, .jsonLines:
            return JSONRenderer.renderDocument(source, format: format, settings: settings)
        }
    }
}

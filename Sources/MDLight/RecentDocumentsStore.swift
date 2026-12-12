import Foundation

struct RecentMarkdownFile {
    let url: URL
    let opened: Date?

    struct Folder {
        let url: URL
        var files: [RecentMarkdownFile]
    }

    /// Keep both folders and files in recency order, even for identically named folders.
    static func grouped(_ files: [Self], matching query: String) -> [Folder] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var groups: [Folder] = []
        for file in files where query.isEmpty || file.url.path.localizedStandardContains(query) {
            let folder = file.url.deletingLastPathComponent()
            if let index = groups.firstIndex(where: { $0.url == folder }) {
                groups[index].files.append(file)
            } else {
                groups.append(Folder(url: folder, files: [file]))
            }
        }
        return groups
    }
}

enum RecentDocumentsStore {
    static let didChange = Notification.Name("MDLightRecentDocumentsDidChange")
    private static let key = "recentDocumentPaths"
    private static let markdownKey = "recentMarkdownPaths"
    private static let dateKey = "recentMarkdownOpenDates"

    private static func markdownPaths(_ defaults: UserDefaults) -> [String] {
        let paths = defaults.stringArray(forKey: markdownKey) ?? defaults.stringArray(forKey: key) ?? []
        return paths.filter { DocumentFormat.markdownExtensions.contains(($0 as NSString).pathExtension.lowercased()) }
    }

    static func note(_ url: URL, defaults: UserDefaults = .standard) {
        guard url.isFileURL else { return }
        let path = url.standardizedFileURL.path
        // Migrate the original mixed list before writing any new entry.
        var markdown = markdownPaths(defaults)
        if DocumentFormat.markdownExtensions.contains(url.pathExtension.lowercased()) {
            markdown.removeAll { $0 == path }
            markdown.insert(path, at: 0)
            markdown = Array(markdown.prefix(20))
            var dates = defaults.dictionary(forKey: dateKey) as? [String: Date] ?? [:]
            dates[path] = Date()
            defaults.set(dates.filter { markdown.contains($0.key) }, forKey: dateKey)
        }
        defaults.set(markdown, forKey: markdownKey)
        var paths = defaults.stringArray(forKey: key) ?? []
        paths.removeAll { $0 == path }
        paths.insert(path, at: 0)
        defaults.set(Array(paths.prefix(20)), forKey: key)
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    static func markdownFiles(defaults: UserDefaults = .standard) -> [RecentMarkdownFile] {
        let dates = defaults.dictionary(forKey: dateKey) as? [String: Date] ?? [:]
        return markdownPaths(defaults).compactMap { path in
            var directory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &directory), !directory.boolValue else { return nil }
            return RecentMarkdownFile(url: URL(fileURLWithPath: path), opened: dates[path])
        }
    }

    static func urls() -> [URL] {
        let paths = UserDefaults.standard.stringArray(forKey: key) ?? []
        return paths.filter { FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    static func clear(defaults: UserDefaults = .standard) {
        for name in [key, markdownKey, dateKey] { defaults.removeObject(forKey: name) }
        NotificationCenter.default.post(name: didChange, object: nil)
    }
}

import AppKit

enum ReviewTests {
    static func run(expect: (Bool, String) -> Void) {
        do {
            try testRecentFiles(expect)
            try testComments(expect)
        } catch {
            expect(false, "Review tests failed with \(error)")
        }
    }

    private static func testRecentFiles(_ expect: (Bool, String) -> Void) throws {
        let suite = "MDLightTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let folders = [root.appendingPathComponent("one/docs"), root.appendingPathComponent("two/docs")]
        for folder in folders {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let urls = (0..<24).map { folders[$0 % 2].appendingPathComponent("note-\($0).md") }
        for file in urls { try Data().write(to: file) }
        let json = root.appendingPathComponent("other.json")
        try Data().write(to: json)
        defaults.set([json.path, urls[0].path], forKey: "recentDocumentPaths")
        RecentDocumentsStore.note(json, defaults: defaults)
        expect(RecentDocumentsStore.markdownFiles(defaults: defaults).map(\.url.path) == [urls[0].path], "migrates existing Markdown history without JSON")
        for url in urls { RecentDocumentsStore.note(url, defaults: defaults) }
        RecentDocumentsStore.note(urls[8], defaults: defaults)
        RecentDocumentsStore.note(json, defaults: defaults)
        let files = RecentDocumentsStore.markdownFiles(defaults: defaults)
        expect(files.count == 20 && Set(files.map(\.url.path)).count == 20, "keeps twenty distinct Markdown files independently of JSON")
        expect(files[0].url.path == urls[8].path && files[1].url.path == urls[23].path && files.last?.url.path == urls[4].path, "reopening a file brings it to the front")
        let groups = RecentMarkdownFile.grouped(files, matching: "")
        expect(groups.count == 2 && groups.first?.url.path == folders[0].path && groups.last?.url.path == folders[1].path, "group order uses full folder paths and most recent open")
        expect(groups.first?.files[1].url.path == urls[22].path, "keeps newest files first within each folder")
        expect(RecentMarkdownFile.grouped(files, matching: "TWO/docs").count == 1, "filters by parent folder without case sensitivity")
        try FileManager.default.removeItem(at: urls[8])
        expect(RecentDocumentsStore.markdownFiles(defaults: defaults).count == 19, "skips missing files")
        RecentDocumentsStore.clear(defaults: defaults)
        expect(RecentDocumentsStore.markdownFiles(defaults: defaults).isEmpty, "clearing history clears the home screen")
    }

    private static func testComments(_ expect: (Bool, String) -> Void) throws {
        let settings = ReadingSettings(mode: .reader, font: .sans, theme: .light, fontSize: 17,
                                       lineWidth: 620, showOutline: true, markerPenName: "Yellow", showStats: true)
        func render(_ source: String) -> DocumentRenderResult { MarkdownRenderer.renderDocument(source, settings: settings) }
        func edit(_ text: String, _ original: ReviewComment?, _ updated: ReviewComment) throws -> String {
            let (range, string) = try ReviewFile.edit(in: text as NSString, original: original, updated: updated)
            return (text as NSString).replacingCharacters(in: range, with: string)
        }

        let source = "# Review 📖\r\n\r\nOne **short** phrase.\r\n\r\n- [ ] Another **short** phrase."
        let result = render(source)
        let preview = result.attributedString.string as NSString
        let range = preview.range(of: "short phrase", options: .backwards)
        var note = ReviewComment.draft(selection: range, preview: preview, source: source as NSString,
                                       blocks: result.blocks, headings: result.headings)
        note.text = "Please check <!-- --> | \"quotes\"\nsecond line 📚\u{2028}end"
        let markup = try note.markup()
        expect(ReviewComment.parse(markup) == note && !markup.contains(where: { $0.isNewline }), "round-trips multiline comments and Unicode as one safe HTML line")
        expect(markup.components(separatedBy: "-->").count == 2, "pasted comments cannot close the metadata early")
        expect(note.line == 5 && note.section == "Review 📖", "records the block line and section after CRLF and emoji")
        let first = try edit(source, nil, note)
        expect(first == source + "\r\n\r\n" + markup + "\r\n", "preserves Markdown bytes and CRLF on insert")
        let reopened = render(first)
        expect(reopened.comments.first?.previewRange == range, "anchors repeated text on the selected occurrence")
        expect(reopened.attributedString.string == result.attributedString.string && reopened.tasksTotal == 1, "keeps metadata out of the reader, tasks and print content")
        var second = ReviewComment(text: "Check the whole document")
        let both = try edit(first, nil, second)
        expect(render(both).comments.count == 2, "accepts multiple comments and document-wide comments")
        var reply = note
        reply.reply = "Done"
        let answered = try edit(both, note, reply)
        expect(render(answered).comments.first?.note.reply == "Done", "reads external agent replies")
        let staleChange = try? edit(answered, note, note)
        expect(staleChange == nil, "prevents stale edits from erasing an agent reply")
        let original = second
        second.status = .resolved
        let resolved = try edit(answered, original, second)
        let handoff = ReviewFile.handoff(path: "/tmp/Plan.md", comments: render(resolved).comments)
        expect(handoff.contains(note.id) && handoff.contains("/tmp/Plan.md") && !handoff.contains(second.id), "agent handoff includes only open feedback and identifies the file")
        let (removeRange, replacement) = try ReviewFile.edit(in: resolved as NSString, original: second, updated: nil)
        let deleted = (resolved as NSString).replacingCharacters(in: removeRange, with: replacement)
        expect(!deleted.contains(second.id) && deleted.contains(note.id) && deleted.hasPrefix(source), "removing a resolved record preserves the source and other comments")
        let restored = try edit(resolved, second, original)
        expect(restored == answered, "resolve and reopen affect only the targeted record")
        let moved = render("New heading\n\nOnly short phrase.\n\n" + markup)
        expect(moved.comments.first?.previewRange != nil, "reattaches a unique quote after edits")
        let ambiguous = render("short phrase or short phrase?\n\n" + markup)
        expect(ambiguous.comments.first?.previewRange == nil, "preserves feedback without guessing at ambiguous text")
        let code = "````md\n```\n\(markup)\n````\n"
        expect(render(code).comments.isEmpty && render(code).attributedString.string.contains(markup), "ignores examples inside fenced code")
        let unsafe = try? edit("~~~js\nlet unfinished", nil, note)
        expect(unsafe == nil, "never appends a comment inside an unclosed fence")
        let malformed = "<!-- mdlight:comment broken -->"
        expect(render(malformed).attributedString.string.contains(malformed), "keeps malformed records visible for recovery")
    }
}

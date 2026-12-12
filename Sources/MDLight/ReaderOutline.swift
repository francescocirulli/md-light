import AppKit

final class ReaderOutline: NSView, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private let title = NSTextField(labelWithString: "Contents")
    private let search = NSSearchField()
    private let scroll = NSScrollView()
    private let table = NSTableView()
    private let message = NSTextField(labelWithString: "")
    private var headings: [OutlineHeading] = []
    private var rows: [Int] = []
    private var current: Int?
    private var palette = ReaderPalette.palette(for: .system)
    var onJump: ((OutlineHeading) -> Void)?

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        search.placeholderString = "Filter headings"
        search.sendsWholeSearchString = true
        search.setAccessibilityLabel("Filter headings")
        search.delegate = self
        search.target = self
        search.action = #selector(submit)
        message.alignment = .center
        message.font = .systemFont(ofSize: 13)

        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("heading"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.backgroundColor = .clear
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.rowHeight = 28
        table.style = .plain
        table.selectionHighlightStyle = .none
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(jump)
        scroll.documentView = table
        for view in [title, search, scroll, message] { addSubview(view) }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        palette.background.setFill()
        dirtyRect.fill()
        palette.foreground.withAlphaComponent(0.035).setFill()
        dirtyRect.fill()
    }

    override func layout() {
        super.layout()
        title.frame = NSRect(x: 16, y: 18, width: bounds.width - 32, height: 20)
        search.frame = NSRect(x: 12, y: 48, width: bounds.width - 24, height: 24)
        scroll.frame = NSRect(x: 7, y: 84, width: bounds.width - 14, height: max(0, bounds.height - 90))
        table.tableColumns.first?.width = scroll.contentSize.width
        message.frame = NSRect(x: 0, y: 100, width: bounds.width, height: 20)
    }

    func update(_ headings: [OutlineHeading], palette: ReaderPalette) {
        self.headings = headings
        self.palette = palette
        needsDisplay = true
        title.textColor = palette.foreground
        message.textColor = palette.secondary
        current = nil
        filter()
    }

    func controlTextDidChange(_ obj: Notification) { filter() }

    private func filter() {
        let query = search.stringValue.trimmingCharacters(in: .whitespaces)
        rows = headings.indices.filter { query.isEmpty || headings[$0].title.localizedStandardContains(query) }
        message.stringValue = headings.isEmpty ? "No headings" : "No matching headings"
        message.isHidden = !rows.isEmpty
        table.reloadData()
        if let current { reveal(current) }
    }

    func track(location: Int, inSource: Bool) {
        var low = 0
        var high = headings.count
        while low < high {
            let mid = (low + high) / 2
            let start = inSource ? headings[mid].sourceLocation : headings[mid].previewRange.location
            if start <= location { low = mid + 1 } else { high = mid }
        }
        let next = low - 1
        guard current != next else { return }
        let previous = current
        current = next
        for index in [previous, next].compactMap({ $0 }) {
            if let row = rows.firstIndex(of: index) {
                table.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integer: 0))
            }
        }
        reveal(next)
    }

    private func reveal(_ index: Int) {
        if let row = rows.firstIndex(of: index) { table.scrollRowToVisible(row) }
    }

    @objc private func submit() {
        guard !search.stringValue.isEmpty, let first = rows.first else { return }
        onJump?(headings[first])
    }

    @objc private func jump() {
        let row = table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
        guard rows.indices.contains(row) else { return }
        onJump?(headings[rows[row]])
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("outlineRow")
        let cell = tableView.makeView(withIdentifier: id, owner: self) as? HeadingCell ?? HeadingCell()
        cell.identifier = id
        let index = rows[row]
        let heading = headings[index]
        let active = index == current
        cell.indent = CGFloat(heading.level - 1) * 11
        cell.toolTip = heading.title
        cell.label.stringValue = heading.title
        cell.label.font = .systemFont(ofSize: 13, weight: active || heading.level == 1 ? .semibold : .regular)
        cell.label.textColor = active ? palette.link : (heading.level <= 2 ? palette.foreground : palette.secondary)
        cell.tint = active ? palette.link.withAlphaComponent(0.11) : nil
        cell.needsLayout = true
        cell.needsDisplay = true
        return cell
    }
}

private final class HeadingCell: NSTableCellView {
    let label = NSTextField(labelWithString: "")
    var indent: CGFloat = 0
    var tint: NSColor?

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        textField = label
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        label.frame = NSRect(x: 9 + indent, y: floor((bounds.height - 17) / 2), width: max(0, bounds.width - 18 - indent), height: 17)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let tint else { return }
        tint.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
    }
}

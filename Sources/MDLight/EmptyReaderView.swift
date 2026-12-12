import AppKit

/// Only shown over an empty reader. The document itself stays empty.
final class EmptyReaderView: NSStackView {
    init(target: MarkdownWindowController) {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .centerX
        spacing = 12

        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.widthAnchor.constraint(equalToConstant: 80).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 80).isActive = true
        addArrangedSubview(icon)

        let title = NSTextField(labelWithString: "MDLight")
        title.font = .systemFont(ofSize: 26, weight: .bold)
        addArrangedSubview(title)
        let subtitle = NSTextField(labelWithString: "Open a Markdown or JSON file, or start writing.")
        subtitle.textColor = .secondaryLabelColor
        addArrangedSubview(subtitle)
        setCustomSpacing(22, after: subtitle)

        let open = NSButton(title: "Open File…", target: NSDocumentController.shared, action: #selector(NSDocumentController.openDocument(_:)))
        let write = NSButton(title: "Start Writing", target: target, action: #selector(MarkdownWindowController.selectEditorMode(_:)))
        open.bezelColor = .controlAccentColor
        for button in [write, open] {
            button.controlSize = .large
            button.widthAnchor.constraint(equalToConstant: 132).isActive = true
        }
        let actions = NSStackView(views: [write, open])
        actions.spacing = 12
        addArrangedSubview(actions)
    }

    required init?(coder: NSCoder) { fatalError() }
}

import AppKit

// Inspect review feedback from an agent or script without opening any windows.
if CommandLine.arguments.dropFirst().first == "--comments" {
    guard CommandLine.arguments.count == 3 else {
        fputs("usage: mdlight --comments file.md\n", stderr)
        exit(2)
    }
    do {
        let url = URL(fileURLWithPath: CommandLine.arguments[2])
        let data = try Data(contentsOf: url)
        guard let source = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        for item in ReviewFile(source as NSString).comments where item.note.status == .open {
            print(try item.note.json())
        }
        exit(0)
    } catch {
        fputs("mdlight: \(error.localizedDescription)\n", stderr)
        exit(1)
    }
}

let application = NSApplication.shared
let appDelegate = AppDelegate()

application.delegate = appDelegate
application.setActivationPolicy(.regular)
application.run()

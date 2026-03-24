import AppKit

/// Menu bar item: Create new note, Quit.
final class StatusMenuController: NSObject {
    private let statusItem: NSStatusItem
    private let onCreateNote: () -> Void

    init(onCreateNote: @escaping () -> Void) {
        self.onCreateNote = onCreateNote
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        if let button = statusItem.button {
            button.toolTip = "Stuck — Create new note"
            let symbolConfig = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            let symbol = NSImage(systemSymbolName: "note.text", accessibilityDescription: "Stuck")?
                .withSymbolConfiguration(symbolConfig)
            if let symbol {
                symbol.isTemplate = true
                button.image = symbol
                button.imagePosition = .imageOnly
                button.title = ""
            } else {
                // SF Symbol unavailable — use text so the item still has non-zero width.
                button.image = nil
                button.imagePosition = .noImage
                button.title = "Stuck"
                button.font = .systemFont(ofSize: 11, weight: .semibold)
            }
        }

        let menu = NSMenu()
        let create = NSMenuItem(
            title: "Create new note",
            action: #selector(createNote),
            keyEquivalent: ""
        )
        create.target = self
        menu.addItem(create)
        menu.addItem(.separator())
        let quit = NSMenuItem(
            title: "Quit Stuck",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        quit.target = NSApp
        menu.addItem(quit)
        statusItem.menu = menu
    }

    @objc private func createNote() {
        onCreateNote()
    }
}

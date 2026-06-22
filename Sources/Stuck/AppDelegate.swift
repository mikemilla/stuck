import AppKit
import Carbon.HIToolbox
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var notes: [StickyNoteController] = []
    private var notesAreHidden = false

    // Strong reference — if this is deallocated the menu bar item vanishes.
    private var statusItem: NSStatusItem!
    private var toggleVisibilityItem: NSMenuItem!
    private var launchAtLoginItem: NSMenuItem!

    private var hotKeyRef: EventHotKeyRef?
    private var toggleHotKeyRef: EventHotKeyRef?

    /// Coalesces rapid persist requests (e.g. per keystroke) into one disk write.
    private var persistWorkItem: DispatchWorkItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        if let button = statusItem.button {
            let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
            if let img = NSImage(systemSymbolName: "note.text", accessibilityDescription: "Stuck")?
                .withSymbolConfiguration(config) {
                img.isTemplate = true
                button.image = img
            } else {
                button.title = "📝"
            }
        }

        let menu = NSMenu()
        let newNoteItem = NSMenuItem(title: "Create new note", action: #selector(newNote), keyEquivalent: "N")
        newNoteItem.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(newNoteItem)

        toggleVisibilityItem = NSMenuItem(title: "Hide All Notes", action: #selector(toggleNotesVisibility), keyEquivalent: "H")
        toggleVisibilityItem.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(toggleVisibilityItem)

        menu.addItem(.separator())
        launchAtLoginItem = NSMenuItem(title: "Open at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        menu.addItem(launchAtLoginItem)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Stuck", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu

        registerGlobalHotKey()
        setUpLaunchAtLogin()
        restoreSavedNotes()
    }

    /// Provides Cut / Copy / Paste / Select All so ⌘C/V/X/A work in the borderless text view.
    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "Quit Stuck", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        editMenu.addItem(NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z"))
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    // MARK: - Global hotkeys

    private func registerGlobalHotKey() {
        let sig = fourCharCode("STCK")
        let mods = UInt32(cmdKey | shiftKey)

        // ⌘⇧N — new note
        var newNoteRef: EventHotKeyRef?
        RegisterEventHotKey(UInt32(kVK_ANSI_N), mods,
                            EventHotKeyID(signature: sig, id: 1),
                            GetApplicationEventTarget(), 0, &newNoteRef)
        hotKeyRef = newNoteRef

        // ⌘⇧H — toggle notes visibility
        var toggleRef: EventHotKeyRef?
        RegisterEventHotKey(UInt32(kVK_ANSI_H), mods,
                            EventHotKeyID(signature: sig, id: 2),
                            GetApplicationEventTarget(), 0, &toggleRef)
        toggleHotKeyRef = toggleRef

        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData -> OSStatus in
            guard let userData else { return OSStatus(eventNotHandledErr) }
            let delegate = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
            var hotKeyID = EventHotKeyID()
            let err = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                        EventParamType(typeEventHotKeyID),
                                        nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard err == noErr, hotKeyID.signature == fourCharCode("STCK") else {
                return OSStatus(eventNotHandledErr)
            }
            switch hotKeyID.id {
            case 1: DispatchQueue.main.async { delegate.newNote() }
            case 2: DispatchQueue.main.async { delegate.toggleNotesVisibility() }
            default: return OSStatus(eventNotHandledErr)
            }
            return noErr
        }, 1, &eventType, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    @objc private func toggleNotesVisibility() {
        if notesAreHidden {
            notes.forEach { $0.show() }
            notesAreHidden = false
            toggleVisibilityItem.title = "Hide All Notes"
        } else {
            notes.forEach { $0.hide() }
            notesAreHidden = true
            toggleVisibilityItem.title = "Show All Notes"
        }
    }

    @objc private func newNote() {
        let controller = makeNote()
        controller.showEditing()
    }

    /// Creates a note and wires up close/state-change persistence, without showing it.
    private func makeNote() -> StickyNoteController {
        let controller = StickyNoteController()
        controller.onClose = { [weak self, weak controller] in
            guard let self, let controller else { return }
            self.notes.removeAll { $0 === controller }
            self.persistNotesNow()
        }
        controller.onStateChanged = { [weak self] in
            self?.schedulePersist()
        }
        notes.append(controller)
        return controller
    }

    // MARK: - Persistence

    private func restoreSavedNotes() {
        for state in NotePersistence.shared.load() {
            let controller = makeNote()
            controller.restore(from: state)
        }
    }

    /// Debounced save — used for high-frequency changes like typing.
    private func schedulePersist() {
        persistWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.persistNotesNow() }
        persistWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func persistNotesNow() {
        persistWorkItem?.cancel()
        NotePersistence.shared.save(notes.map { $0.currentState() })
    }

    func applicationWillTerminate(_ notification: Notification) {
        persistNotesNow()
    }

    // MARK: - Launch at login

    /// Enables launch-at-login by default on first run so notes reappear after a restart.
    private func setUpLaunchAtLogin() {
        if SMAppService.mainApp.status == .notRegistered {
            try? SMAppService.mainApp.register()
        }
        updateLaunchAtLoginItem()
    }

    private func updateLaunchAtLoginItem() {
        launchAtLoginItem.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSLog("Stuck: failed to toggle launch at login: \(error)")
        }
        updateLaunchAtLoginItem()
    }
}

private func fourCharCode(_ s: String) -> OSType {
    var result: OSType = 0
    for c in s.utf8.prefix(4) {
        result = result << 8 | OSType(c)
    }
    return result
}

import Foundation

/// Serialized form of a single sticky note. Notes are styled uniformly (one color,
/// font family, alignment and size for the whole note), so a plain string plus those
/// scalars plus the window origin round-trips a note faithfully.
struct NoteState: Codable {
    var text: String
    var x: Double
    var y: Double
    var colorIndex: Int
    var fontFamilyIndex: Int
    var alignmentIndex: Int
    var fontSize: Double
}

/// Reads/writes the open notes to `~/Library/Application Support/Stuck/notes.json`
/// so they can be restored after quit or a machine restart.
final class NotePersistence {
    static let shared = NotePersistence()

    private let fileURL: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent("Stuck", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("notes.json")
    }

    func load() -> [NoteState] {
        guard let data = try? Data(contentsOf: fileURL),
              let states = try? JSONDecoder().decode([NoteState].self, from: data) else {
            return []
        }
        return states
    }

    func save(_ states: [NoteState]) {
        // Don't persist blank notes — they'd reopen as empty windows on relaunch.
        let nonEmpty = states.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard let data = try? JSONEncoder().encode(nonEmpty) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}

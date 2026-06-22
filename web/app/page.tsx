const DOWNLOAD_URL = "/Stuck.zip";

const features = [
  {
    title: "Floats above everything",
    body: "Notes stay on top of your normal windows so a reminder never gets buried.",
  },
  {
    title: "Per-Space, like real sticky notes",
    body: "A note lives on the Space where you create it — it doesn't follow you everywhere.",
  },
  {
    title: "Lives in the menu bar",
    body: "No Dock icon, no window clutter. One click to add a note, or ⌘⇧N from anywhere.",
  },
  {
    title: "Style it your way",
    body: "Nine colors, multiple fonts, alignment and text size — tuned for glanceable notes.",
  },
  {
    title: "Survives a restart",
    body: "Your notes and their positions come back automatically after you reboot.",
  },
  {
    title: "Drag, edit, done",
    body: "Drag anywhere to move a saved note. Double-click to edit. ⌘⌫ to delete.",
  },
];

export default function Home() {
  return (
    <main className="page">
      <div className="container">
        <section className="hero">
          <span className="badge">macOS 13+ · Apple Silicon &amp; Intel</span>
          <h1 className="title">Stuck</h1>
          <p className="tagline">
            Sticky notes that float above your windows — on the Space where you
            put them. Lives in your menu bar.
          </p>

          <div className="cta">
            <a className="download" href={DOWNLOAD_URL} download>
              ↓ Download for macOS
            </a>
            <span className="req">Free · macOS 13 Ventura or later</span>
          </div>

          <div className="preview" aria-hidden="true">
            <div className="note">
              Call <span className="accent">Mom</span> 🌼
            </div>
          </div>
        </section>

        <section className="features">
          {features.map((f) => (
            <div className="feature" key={f.title}>
              <h3>{f.title}</h3>
              <p>{f.body}</p>
            </div>
          ))}
        </section>

        <section className="install">
          <h2>First launch</h2>
          <ol>
            <li>
              Open the downloaded <code>Stuck.zip</code> and drag{" "}
              <code>Stuck.app</code> to your <code>Applications</code> folder.
            </li>
            <li>
              The first time, right-click the app and choose <strong>Open</strong>
              , then confirm — macOS Gatekeeper asks once for apps downloaded
              outside the App Store.
            </li>
            <li>
              Look for the note icon in your menu bar. Click it, or press{" "}
              <kbd>⌘⇧N</kbd>, to create your first note.
            </li>
          </ol>
        </section>

        <footer>
          <div>Made for macOS. No account, no tracking.</div>
          <div className="shortcuts">
            <kbd>⌘⇧N</kbd> new note · <kbd>⌘⇧H</kbd> hide all · <kbd>⌘⌫</kbd>{" "}
            delete · <kbd>⌘F</kbd> font · <kbd>⌘C</kbd> color
          </div>
        </footer>
      </div>
    </main>
  );
}

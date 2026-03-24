# Stuck

Menu bar macOS app: **sticky notes** that float **above normal windows** on the **Space** where you create them.

## Behavior

- **Menu bar icon** (note symbol, or the word **Stuck** if the symbol fails to load): click for **Create new note** or **Quit Stuck**. No Dock icon (`NSApplication.ActivationPolicy.accessory`). If the bar is crowded, check the **»** overflow area at the right of the menu bar (or disable “Automatically hide and show the menu bar” briefly to confirm it’s there).
- **New note**: opens **centered** on the screen that has the pointer (clamped to the visible desktop). **Save** appears under the text; the text view is focused so you can type immediately.
- **Save**: text becomes read-only and non-selectable so **dragging anywhere on the note moves the window**. **Edit** is the only action button (besides the window close button). Window stays at **floating** level above typical app windows.
- **Edit**: returns to editing mode with **Save** again; move the window via the **title bar** while editing.

Notes follow normal macOS window rules per Space (no `canJoinAllSpaces`).

## Build

```bash
swift build -c release
```

**Prefer `Stuck.app`** for normal use — launch from Finder or `open Stuck.app`. A bare `.build/release/Stuck` binary may not behave like a full GUI app bundle.

## App bundle

```bash
./scripts/bundle-app.sh
```

Then open `Stuck.app`. If Gatekeeper complains, use **System Settings → Privacy & Security → Open Anyway**, or right‑click the app → **Open** once.

## Requirements

- macOS 13+
- Xcode / Swift toolchain

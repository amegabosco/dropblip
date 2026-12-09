# Dropblip

A personal macOS menu bar app that shows a popup of actions when you select text, written from scratch in Swift, and able to install and run existing [PopClip extensions](https://www.popclip.app/dev/).

Status: **milestone 1** (popup, extension loader, no-code and script actions). JavaScript extensions come in milestone 2.

## Build and run

Requires macOS 26 and the Swift toolchain from Xcode or the Command Line Tools.

```sh
scripts/build-app.sh          # builds build/Dropblip.app (ad-hoc signed, local only)
open build/Dropblip.app
```

On first launch macOS asks for **Accessibility** access (System Settings → Privacy & Security → Accessibility). Dropblip needs it to read the selected text and to send key presses. The build script signs with your Apple Development certificate if you have one, so the permission survives rebuilds. Without one it signs ad-hoc, and macOS forgets the permission after each rebuild: remove Dropblip from that list and add it again.

Run the tests and the compatibility checker:

```sh
swift test
swift run dropblip-lint path/to/PopClip-Extensions   # any folder of .popclipext packages or snippets
```

## Using it

- Select text in any app; the popup appears above the selection.
- Built-in actions: **Copy**, **Cut**, **Paste**, **Open Path** (opens a selected file or folder path such as `~/Documents/report.pdf`; hold ⌥ to reveal it in Finder instead), **Open Link**, and **Install Extension** (shown when the selection is a `#popclip` snippet).
- Install PopClip extensions by double-clicking a `.popclipext` / `.popclipextz`, with **Install Extension…** in the menu bar, or by selecting a snippet and clicking Install. They are stored in `~/Library/Application Support/Dropblip/Extensions`.
- Settings (menu bar → Settings…) lets you enable, disable and reorder extensions, set their options, see compatibility notes, and exclude apps.

## PopClip compatibility (milestone 1)

| Feature | Status |
|---|---|
| Config formats: YAML, JSON, plist (legacy keys), `Config.js`/`.ts` headers, snippets | ✅ |
| Case and separator insensitive keys, legacy aliases, localised strings | ✅ |
| Inheritance of top-level properties, single-action shorthand, static submenus | ✅ |
| Requirements (`text`, `copy`, `cut`, `paste`, `url`, `urls`, `isurl`, `email`, `emails`, `path`, `option-x=y`, `!` negation), `regex`, `requiredApps`, `excludedApps` | ✅ (`formatting` always false for now) |
| URL, key press, service, shortcut, shell script, AppleScript actions | ✅ |
| `before` / `after` steps | ✅ (`preview-result` behaves like `show-result`) |
| Options (string, boolean, multiple, secret in Keychain) | ✅ |
| Icons: text, emoji, SF Symbols, files, `svg:`, `data:`, modifiers | ✅ (`iconify:` falls back to the title) |
| JavaScript actions and modules, `network` entitlement, bundled libraries | Milestone 2 |
| `captureHtml` / Markdown / RTF, dynamic actions, `auth` sign-in, iconify, `preview-result` | Milestone 3 |

Shell script and AppleScript extensions run code with your permissions, so Dropblip asks you to allow each one once.

## Layout

```
Sources/DropblipCore     platform-independent: config loading, key normalisation, matching, script variables, key combos
Sources/Dropblip         the app: selection watching/reading, popup, action runners, settings, extension store
Sources/dropblip-lint    CLI that loads extensions and reports what isn't supported yet
Tests/DropblipCoreTests  unit tests and fixture extensions
```

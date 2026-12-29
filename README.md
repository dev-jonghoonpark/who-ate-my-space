<p align="center">
  <img src="Resources/Assets.xcassets/AppIcon.appiconset/icon_256.png" alt="Who Ate My Space app icon" width="128" height="128">
</p>

<h1 align="center">Who Ate My Space</h1>

> 🇰🇷 한국어 문서는 [README.ko.md](README.ko.md)를 참고하세요.

A disk-usage visualizer for macOS — a native SwiftUI app inspired by Windows'
[SpaceSniffer](https://www.uderzo.it/main_products/space_sniffer/).

It scans a folder or volume and renders every file and folder as a **treemap
whose area is proportional to size**. See what's eating your disk at a glance,
then clean it up straight to the Trash — or
[hand the results to an AI agent](#ask-an-ai-agent-what-to-delete) and ask what
is safe to delete.

![Who Ate My Space — scanning the root (/)](docs/screenshot.png)

> A scan of the root (`/`) with the **Export** menu open. Folder headers show
> name and size; files are filled with type-based colors (e.g. magenta = disk
> image `rootfs.img`, orange = archive `Other.zip`).
>
> The total (629.94 GB) is larger than the disk (494.38 GB) because an external
> drive mounted under `/Volumes` is included in the scan. See
> [How sizes are counted](#how-sizes-are-counted).

## Features

- Parallel recursive scan of folders/volumes (size on disk, similar to `du`)
- Shared storage counted once: firmlinks, double mounts, grafted disk images, APFS clones and hard links ([details](#how-sizes-are-counted))
- Squarified treemap rendering (SwiftUI Canvas)
- Color by file type, with a legend
- Two-way navigation: click a folder to zoom in, breadcrumb / up-one-level to zoom out
- Hover to show path and size, with highlight
- Right-click menu: Reveal in Finder / Open / Zoom in here / Copy path / Move to Trash
- Volume free / total capacity display
- **Export for AI**: copy a ready-made prompt with the report, or save the report as Markdown / JSON ([how to use it](#ask-an-ai-agent-what-to-delete))
- One-click shortcut to **System Settings → Storage**
- English / Korean localization (follows the system language)

## Install

1. Download `WhoAteMySpace.dmg` from the [latest release](https://github.com/dev-jonghoonpark/who-ate-my-space/releases/latest), open it, and
   drag the app to Applications.
2. The build is **ad-hoc signed (not notarized)**. On first launch, right-click
   the app → **Open** → **Open** to get past Gatekeeper.

The released build requires macOS 13 (Ventura) or later on Apple Silicon (arm64).
To build it yourself, see [Build & run](#build--run).

## Ask an AI agent what to delete

The treemap shows _what_ is big, but not whether it is safe to delete. The
**Export** menu condenses the scan into a report you can give to an AI chat or
agent.

1. Scan a folder. To ask about just one part of it, zoom into that folder: the
   report covers **the folder you are currently viewing**.
2. Choose an option from **Export** in the header bar:

   | Menu item | What you get | Use it for |
   | --- | --- | --- |
   | **Copy AI prompt** | A ready-made question + the Markdown report, on the clipboard | Pasting straight into an AI chat or agent |
   | **Save as Markdown…** | `disk-usage-<date>.md` (report only) | Attaching to a chat, or an agent that can read files |
   | **Save as JSON…** | `disk-usage-<date>.json` (report only) | Scripts and other tools |

3. Paste the prompt, or give the agent the saved file along with your own question.

The ready-made question follows the app's language (English or Korean). It asks
the AI to:

- recommend what is safe to delete, largest savings first
- explain what each item is, what happens if you delete it, and the safest way to remove it
- list anything it is unsure about separately as "check before deleting", and not recommend deleting system files

Saved files **don't include this question**, so add your own. For example:

> Read `disk-usage-2026-11-30.md`. Which developer caches and build artifacts can
> be regenerated? List them by size with the safest cleanup method. Don't delete
> anything.

### What's in the report

A full scan can contain millions of items, so the report is shortened to fit in
an AI conversation:

- It lists the **largest items (up to 1,500)**. The cutoff starts at 0.05% of the
  folder's size (at least 1 MB) and doubles until the list fits.
- In folders that also have listed items, the rest appear as
  `(N smaller items)` with their combined size. The JSON report includes these
  totals for every folder that has smaller items.
- It includes sizes on disk, volume capacity and free space (when
  available), and the **last-modified date of files**. Folders have no date,
  because a folder's date doesn't show whether the files inside are in use.
- Folders the app couldn't read are marked `[partially scanned: permission denied]`
  (`incomplete` in JSON).

The tree in the Markdown report looks like this (made-up data):

```
  120.5 GB              /Users/me/
   42.1 GB                Library/
   31.9 GB                  Containers/
   31.9 GB  2026-11-20        Docker.raw
   10.2 GB                  (84 smaller items)
    8.4 GB  2025-03-02    old-backup.zip
     70 GB                (312 smaller items)
```

### Before you share it

- **Reports contain file and folder names and paths**, which can reveal your
  username, project names or clients. The app never sends the report itself, but
  once you paste or attach it, the AI service you use receives it. Check it
  first, or zoom into a narrower folder before exporting.
- **Check the AI's answer before deleting anything.** It sees names, sizes and
  dates, not file contents, and it can be wrong. If your agent can run commands,
  tell it not to delete anything without your approval.

## How sizes are counted

Sizes are the space allocated on disk. macOS can show the same storage in more
than one place, so the scanner avoids counting it twice:

- **Firmlinks**: folders such as `/Users` and `/Applications` aren't scanned again under `/System/Volumes/Data`.
- **Double mounts**: a volume mounted in two places is scanned once.
- **Grafted disk images** (`Preboot/Cryptexes`): skipped, because the image file is already counted.
- **APFS clones**: the first copy found counts in full; later ones add only the blocks they don't share. A Finder duplicate can therefore show a size near zero.
- **Hard links**: the first link found counts in full; the others count as zero (e.g. pnpm stores).

Other volumes mounted inside the scanned folder, such as external drives under
`/Volumes`, are scanned too. A scan of `/` can therefore show a total larger
than the startup disk.

Symbolic links inside the scanned folder aren't followed. If you choose a folder
through a symbolic link, the app scans the real folder.

Because of this, the size shown for a clone or hard link isn't always the space
you would free by deleting it.

## Not real-time — rescan to refresh

The treemap is a **snapshot taken at scan time**, not a live view. If files
change on disk after a scan (you delete something in Finder, a download
finishes, a build writes new artifacts), the treemap will **not** update on its
own.

To see the current state, click **Rescan** (the ↻ button in the toolbar) — it
re-runs the scan on the same root. Moving an item to the Trash from inside the
app _does_ update the treemap immediately, since the app knows about that
change; everything else needs a rescan.

## Build requirements

- macOS 13 (Ventura) or later
- Xcode 15+
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

## Build & run

```bash
# 1) Generate the Xcode project
xcodegen generate

# 2-a) Open in Xcode and run
open WhoAteMySpace.xcodeproj
#     → select the "My Mac" target, then Run (⌘R)

# 2-b) Or build from the command line
xcodebuild -scheme WhoAteMySpace -configuration Debug build

# Tests
xcodebuild -scheme WhoAteMySpace -destination 'platform=macOS' test
```

## Permissions — Full Disk Access is safe to grant

This app runs **non-sandboxed**. A folder you pick via `Choose folder` is
scanned without extra permission, but to scan **system-protected areas** (other
users' folders, some system paths, etc.) macOS requires Full Disk Access.

> System Settings → Privacy & Security → **Full Disk Access** → add `WhoAteMySpace.app`

**It is safe to grant all storage / disk permissions.** To
draw the treemap, the app reads file and folder names, sizes and other metadata,
not file contents. Exporting also reads the last-modified dates of the listed
files. There is **no networking code in the project** — the app doesn't upload
or send anything off your machine. It never opens a socket, never makes an HTTP request,
and has no analytics or telemetry. The app acts on your files only when
you ask it to: Reveal in Finder, Open, Copy path, and Move to Trash (which asks
for confirmation). **Export** only copies a report to the clipboard or saves it
where you choose; [sharing that report](#before-you-share-it) is up to you. The
source is open — you can verify every file operation in
[`FileActions.swift`](Sources/WhoAteMySpace/Utilities/FileActions.swift),
[`DiskScanner.swift`](Sources/WhoAteMySpace/Scanner/DiskScanner.swift) and
[`AnalysisExport.swift`](Sources/WhoAteMySpace/Utilities/AnalysisExport.swift).

Without permission, inaccessible items are skipped and the scan continues.

## Distribution (outside the App Store — dmg)

Distribution outside the App Store requires **Developer ID signing +
notarization** (Apple Developer Program membership, $99/year).

```bash
# 1) Release build → .app
xcodebuild -scheme WhoAteMySpace -configuration Release \
  -derivedDataPath build clean build

APP="build/Build/Products/Release/WhoAteMySpace.app"

# 2) Sign with a Developer ID Application certificate (with Hardened Runtime)
codesign --force --deep --options runtime \
  --sign "Developer ID Application: YOUR NAME (TEAMID)" "$APP"

# 3) Package as a dmg
hdiutil create -volname "Who Ate My Space" -srcfolder "$APP" \
  -ov -format UDZO WhoAteMySpace.dmg

# 4) Notarize (with an app-specific password or keychain profile)
xcrun notarytool submit WhoAteMySpace.dmg \
  --apple-id "you@example.com" --team-id "TEAMID" \
  --password "APP_SPECIFIC_PASSWORD" --wait

# 5) Staple the notarization ticket
xcrun stapler staple WhoAteMySpace.dmg
```

Verify:

```bash
spctl -a -vvv -t install WhoAteMySpace.dmg   # Gatekeeper check
codesign -dvvv "$APP"                          # signature / runtime check
```

> Without an Apple Developer account, you can only run a development-signed
> build locally. Recipients of such a dmg must right-click → "Open" on first
> launch to get past Gatekeeper.

## Localization (i18n)

The UI ships in **English and Korean** and follows the system language. Strings
live in `.lproj` bundles:

```
Resources/
├── en.lproj/   Localizable.strings · InfoPlist.strings
└── ko.lproj/   Localizable.strings · InfoPlist.strings
```

To add a language, create a new `<lang>.lproj` directory with translated
`Localizable.strings` / `InfoPlist.strings`, add its path to `project.yml` as a
`resources` build phase, and list the code in `CFBundleLocalizations` in
`Resources/Info.plist`.

## Structure

```
Sources/WhoAteMySpace/
├── App/         App entry + top-level layout
├── Models/      FileNode (tree node)
├── Scanner/     DiskScanner (parallel recursive scan)
├── Treemap/     TreemapLayout (squarified) + TreemapRect
├── Views/       TreemapView / Breadcrumb / Legend / ScanProgress
├── ViewModels/  ScanViewModel (state / navigation / file ops)
└── Utilities/   AnalysisExport (AI / Markdown / JSON report) / FileColor / FileActions / ByteFormatter

Resources/       App icon (Assets.xcassets), localized strings, Info.plist, entitlements
Scripts/         make-icon.swift (draws the 1024×1024 app icon)
Tests/           Unit tests (scanner, report, view model, models, treemap layout)
```

## Limitations / roadmap

- Filter & search (size / extension / date), exclude patterns
- Live monitoring, multiple volumes, snapshot comparison
- Quick Look preview
- Option to stay on one volume (skip other volumes mounted inside the scanned folder)

## License

Released under the [MIT License](LICENSE). © 2026 Jonghoon Park.

## Support

If you find this useful, you can support the project:

<a href="https://github.com/sponsors/dev-jonghoonpark"><img src="https://raw.githubusercontent.com/dev-jonghoonpark/github-style-button-image-generator/refs/heads/main/example/sponsor-button.png" alt="Sponsor" height="32"></a>

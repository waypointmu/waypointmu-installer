# WayPointMU Windows installer: requirements

Status: draft for review. Nothing here is published. Builds run on a Windows CI runner; live tests run on a Windows VM.

## 1. Goals

1. A branded, modern installer that looks like the WayPointMU client (same palette, typography and layout language).
2. Dependency handling: the client's runtime prerequisites are checked and installed, and library dependencies are shown and enforced in the selection tree.
3. A small bootstrapper. Binaries and libraries are downloaded from release sources at install time; the bootstrapper does not carry them.

## 2. Framework

WiX Toolset 5 with the Burn bootstrapper (open source, Microsoft Reciprocal License). MSI packages for the client and the libraries; Burn chains them and handles prerequisites and downloads.

Open point: the default Burn UI (WixStdBA) can be themed, but a Visual-Studio-style selection tree with dependency rules needs a custom bootstrapper application (managed code, WPF). Plan: start with a themed WixStdBA to validate the chain, then replace the UI with a custom BA for the tree and the look.

## 3. Versions: pinned snapshot or latest

Recommendation: a **release manifest**, not a baked version and not a free "latest".

- Each installer release carries a signed-by-hash manifest `manifest.json` listing each component's version, source URL and SHA-256: the client, each library, and the WebView2 prerequisite reference.
- The bootstrapper **bakes the manifest it was built with**. That is the offline, reproducible default: the same installer always installs the same set.
- Online, the installer may check for a newer manifest (for example `channels/beta.json` in the installer repository or on the website). The user sees both sets and chooses, the same "ask" model as the Linux installer (`source = ask`).
- Every download is checked against the manifest hash. A hash mismatch stops that component; nothing unverified is installed.
- Libraries are additionally checked with gmcpkg against the registry root, as the Linux installer does.

Why not "latest" alone: the installed set must be reproducible for support, and an outage or a bad library release must not make a fresh install impossible. Why not a baked version alone: libraries move faster than the installer, and the registry is the source of truth for them.

## 4. Components and dependencies

Selection tree (Visual-Studio style):

| Node | Kind | Notes |
|---|---|---|
| WayPointMU Client | required | MSI from the client release |
| Libraries: Standard (tf-lib, cairn-tf) | required | both clients need them |
| Help | default on | |
| Object Editor | default on | client only |
| Widgets: Layout Core, Art Kit | default on | dependencies of the widgets below |
| Chat, Quickbar, Vitals, Mapper, Layouts, Contrib, Room | optional | each lists its requirements |

Rules:
- Selecting a node selects its requirements; a required node cannot be cleared while a selected node needs it.
- Requirements are read from each package's `mudpackage.json` (`requires`), at build time for the baked manifest and from the downloaded package online.
- Prerequisites: Microsoft Edge WebView2 Runtime (installed if missing, checked by registry, Microsoft's bootstrapper fetched and Authenticode-checked). Visual C++ runtime only if a component needs it (none today).

## 5. Installation method (target)

1. Bootstrapper starts (small, signed when a certificate exists). Shows the branded welcome page and reads the baked manifest.
2. Optional online check for a newer manifest; user chooses the set.
3. Selection tree: client, libraries, dependencies enforced.
4. Install location (per machine, administrator rights needed; existing install detected and reused).
5. Chain: WebView2 if missing → client MSI → library MSIs. Each payload downloaded from its manifest URL, hash-checked, then installed.
6. Libraries are placed in the client's shipped `libs` folder; the client installs missing libraries into the user's own data folder at first start (existing client behaviour).
7. Finish page: what was installed, from where, and a link to the help page. No wpmu: the terminal client is not built for Windows.

Uninstall: from Add/Remove Programs. Removes the program, shortcuts and libraries installed by the installer. Keeps the user's data folder (`%APPDATA%\WaypointMU`).

Upgrade: over an existing install (WiX MSI or the NSIS build) the install folder is reused and the program replaced in place. The NSIS-era uninstall key is `itsnotyoutodayWaypointMU`; the bootstrapper detects it and upgrades rather than adding a second entry.

## 6. Branding

- Palette and typography taken from `waypointmu-ui-common` tokens (`--ui-accent` is `#4c8dff` at time of writing; the full palette is read from the client's theme at build time, not copied by hand).
- Assets: header and side banners, icon, and the Burn theme (`thm.xml`, `thm.wxl`) in English. Generated from the client's artwork, not new artwork.
- No stock installer look: no default WixUI wording or colours.

## 7. Build and release

- `packages/windows-wix/`: Burn bundle, client MSI and library MSIs, theme.
- Build script resolves the manifest into a `wix` include at build time, so the baked versions and hashes match the manifest file that ships alongside.
- CI: Windows runner, `wix build`, artifacts `WayPointMU-Setup-<version>.exe` and `manifest.json`, SHA-256 sums. Attach to a release only with explicit approval (tags trigger releases).
- The bundle is small: bootstrapper and branding only, a few megabytes. Client and libraries come from their release URLs.

## 8. Testing

- Build check on CI (compile, manifest and hash consistency).
- Live tests on a Windows VM: clean install; selection rules; dependency install; offline install from the baked manifest; online "newer manifest" path; upgrade from the NSIS build; uninstall; reinstall; no admin prompt for launching the client.
- Test tooling: Azure VM (az CLI) or VMware, whichever is available; results recorded per run.

## 9. Open items

- Authenticode certificate for the bootstrapper and MSIs (SmartScreen warnings without one).
- Whether the online manifest lives in the installer repository or on the website.
- WebView2 bootstrapper: its download URL is Microsoft's and can change; the hash must be re-checked each release.
- Client CI publishes only the Wails setup for Windows; a bare `WaypointMU.exe` asset (or an MSI) would simplify this.
- Custom bootstrapper (WPF) for the selection tree: decision after the themed WixStdBA prototype.

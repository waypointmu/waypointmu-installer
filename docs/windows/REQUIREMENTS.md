# WayPointMU Windows installer: requirements

> **Read section 13 first.** Sections 4, 5, 10 and 11 describe the first design, one MSI per library chained by Burn with WixStdBA. That design was replaced on 2026-12-23: the libraries come through gmcpkg, and the setup window is a managed bootstrapper application. Where they differ, section 13 is right.

Status: draft for review; sections 1 to 9 are the agreed design, section 10 records what the first WiX implementation decided and what is deferred. Nothing here is published. Builds run on a Windows CI runner; live tests run on a Windows VM. The NSIS build (`packages/windows/WayPointMU.nsi`, `scripts/build-windows.sh`) stays on the branch for reference.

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

Selection tree (Visual-Studio style). Since 0.4.5-beta.6 every c/waypointmu/* package the installer lists is ticked by default, at the registry's latest version at install time (a window run and a silent run alike); the person unticks what they do not want, required ones stay locked, and a package outside c/waypointmu/* would not be pre-ticked:

| Node | Kind | Notes |
|---|---|---|
| WayPointMU Client | required | MSI from the client release |
| Libraries: Standard (cairn-gtf, help) | required | both clients need them |
| Object Editor | default on | client only |
| Widgets: Layout Core, Art Kit | default on | dependencies of the widgets below |
| Chat, Quickbar, Vitals, Mapper, Layouts, Contrib, Room | default on (since 0.4.5-beta.6; can be unticked) | each lists its requirements |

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

Upgrade: over an existing WiX install the install folder is reused and the program replaced in place (MSI major upgrade). An NSIS/Wails-era install is **migrated**: its uninstaller is run silently first (it keeps `%APPDATA%\WaypointMU` and removes its own Add/Remove entry), then the new client is installed, so there is one entry and no leftovers. That old install's uninstall key `itsnotyoutodayWaypointMU` has an **empty `InstallLocation`** and `DisplayVersion` of the old release, so it is found by its `UninstallString` or by `uninstall.exe` in the default folder, not by version or location. A legacy install in a custom folder is uninstalled and the new client goes to the default folder (or the folder chosen).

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
- Client CI publishes only the Wails setup for Windows; a bare `WaypointMU.exe` asset (or an MSI) would simplify this.
- Custom bootstrapper (WPF) for the selection tree: decision after the themed WixStdBA prototype.

## 10. WiX implementation (first cut): decisions, schema, what is deferred

Sources: `packages/windows-wix/` (`Bundle.wxs`, `Client.wxs`, `Library.wxs`, `theme/`), `scripts/windows-manifest.py`, `scripts/build-windows-wix.sh`, `.github/workflows/windows-wix.yml`. Status (2026-12-23): the sources now **build on GitHub Actions (windows-latest)** to the client MSI, the 13 library MSIs, the bundle, an offline bundle, `manifest.json` and `SHA256SUMS` (run 51393635377, branch `windows-wix`); it has been run on a Windows 11 VM (section 12).

### 10.1 Identities (stable for ever; never change them)

| What | Value |
|---|---|
| Client MSI UpgradeCode | `1DC3ADE4-1B6F-40E5-A897-FC2DCE6CA365` |
| Bundle (Burn) UpgradeCode | `A4DFB9F7-5CF8-46A9-BCEC-8FE854D2F45D` |
| Library MSI UpgradeCode | per library, `uuid5(5d3f6a0e-8e0b-4e57-9a63-0f8f9a1b7c21, "waypointmu-library:<name>")`, computed by the script |
| Install folder | `%ProgramFiles%\itsnotyoutoday\WaypointMU` (client `waypointmu-client.exe`, libraries in `libs\`) |
| Install record | `HKLM\SOFTWARE\itsnotyoutoday\WaypointMU` value `InstallDir` (64-bit view), written by the client MSI |
| NSIS-era key | `HKLM\...\Uninstall\itsnotyoutodayWaypointMU` (no `InstallLocation`; `UninstallString` is the quoted path to `uninstall.exe`), detected by the client MSI (`LEGACYEXE`) |

### 10.2 Shape of the chain

`WayPointMU-Setup-<version>.exe` (Burn bundle, WixStdBA, branded) carries only the theme and the baked manifest. At install time it downloads and hash-checks, in order:

1. **WebView2 Runtime**, Microsoft's Evergreen bootstrapper stub (`https://go.microsoft.com/fwlink/p/?LinkId=2124703`), run only if neither registry location has the runtime (`DetectCondition`). The stub is fetched **at build time and embedded in the bundle** (about 1.7 MB, `Compressed="yes"`, no download URL), because the fwlink always serves the newest stub and a pinned hash of a moving download cannot stay valid. The stub downloads the current runtime from Microsoft when it runs. On Windows the build checks that the stub carries a valid Microsoft Authenticode signature. The online, offline and QA bundles of one build carry the same copy.
2. **Client MSI** (`WayPointMU-Client-<ver>.msi`): per machine, x64. Built in CI from `WaypointMU.exe` taken out of the released Wails setup with 7z (installed as `waypointmu-client.exe`). Shortcuts "WaypointMU" in the Start menu and on the desktop. A `MajorUpgrade` with `AllowSameVersionUpgrades` (prereleases differ only in the 4th field). Refuses to run while the client is running (`tasklist` check; plus Windows Installer's files-in-use handling). On an older NSIS/Wails install the MSI runs that install's `uninstall.exe /S _?=<dir>` first (it keeps `%APPDATA%\WaypointMU`) and installs into the same folder. The MSI never touches `%APPDATA%\WaypointMU`. It hides its own Add/Remove entry (`ARPSYSTEMCOMPONENT`); the bundle's entry is the one to uninstall.
3. **One small MSI per library** (`lib-<name>-<ver>.msi`), built in CI around the unchanged, gmcpkg-verified `.mudcpk`, which it copies into `<install>\libs`. Burn can only chain installer packages, so a bare `.mudcpk` cannot be a payload; the MSI is the wrapper. The `.mudcpk` still carries its own signature, which the client checks.

Selection is by bundle variables `OPT_<name>` (dashes become underscores): required libraries have none and always install; a library's `InstallCondition` is `OPT_<itself> OR OPT_<each library that needs it, transitively>`, **generated from each package's `mudpackage.json` `requires`**, so ticking Chat also installs Layout Core and Art Kit even though WixStdBA cannot show that. Unattended: `WayPointMU-Setup-<v>.exe /quiet OPT_waypoint_chat=1`.

Versions: the Burn bundle and the MSIs use a.b.c.d, from the installer/client version: `0.4.5-beta.3` is `0.4.5.3`, `0.4.5-rc.1` is `0.4.5.20001`, `0.4.5` is `0.4.5.65535` (a release sorts above its prereleases).

### 10.3 Manifest schema (`manifest.json`, schema 1)

Written by `scripts/windows-manifest.py manifest` from `versions.env` (CLIENT_TAG, WPMU_TAG, INSTALLER_VERSION), the client's GitHub release, the signed registry checkout and the MSI files the build just made. Never edited by hand. The same run writes the WiX includes the bundle bakes (`manifest-defines.wxi`, `manifest-vars.wxi`, `manifest-chain.wxi`), so bundle and manifest cannot differ; `check` re-hashes the files after the bundle is built.

```
{ "schema": 1,
  "installer": { "version": "0.4.6-beta.1", "bundle_version": "0.4.6.1" },
  "generated_at": "...Z", "generated_by": "scripts/windows-manifest.py",
  "base_url": "https://github.com/waypointmu/waypointmu-installer/releases/download/v0.4.6-beta.1",
  "components": [
    { "id": "client", "kind": "client|library|prerequisite", "title": "...", "version": "...",
      "url": "<base_url>/<file>", "file": "...", "size": 1234,
      "sha256": "<hex>", "sha512": "<hex>",     # sha256 is the published checksum; Burn itself verifies SHA-512
      "requires": ["<component id>", ...],       # from the package's mudpackage.json, closed over by the build
      "default_on": true, "required": true,
      # library only: "group", "description", "package": { "file", "sha256", "registry_url", "registry_commit" }
      # client only:  "source": { "release", "asset", "asset_sha256", "exe_sha256" }
      # webview2:     "embedded": true (no "url": the stub is inside the bundle), "source_url", "install_only_if_missing": true } ] }
```

`url`/`sha256` describe the MSI Burn downloads. `package.sha256` is the hash of the `.mudcpk` inside it (the registry's own file), and `registry_url` is where that file lives in the registry at the commit the build used (that commit must be pushed to be reachable). Which libraries there are comes from the clients (`scripts/resolve-libs.py`): Standard (what wpmu also needs) is required, Core is what others need or what needs nothing, Widgets the rest; all are ticked. The client MSI carries them in `libs\` beside the program.

### 10.4 Look and what WixStdBA can and cannot do

Done: dark theme in the client palette (`--bg`, `--ui-panel`, `--ui-accent` ...; Segoe UI), left panel with the client's own icon, a license page (GPL text from `LICENSE` as RTF, accept box), an Options page with the install folder and one check box per optional library labelled with what it needs, a progress page, repair/uninstall page, success/failure pages; images generated by `scripts/windows-wix-assets.py` from the client's `appicon.png`.

Cannot (WixStdBA): a Visual-Studio-style tree; selecting or greying dependent items as you click (dependencies are enforced at install time by the generated conditions, not shown in the UI); the package-selection check boxes' binding to variables is believed to work through the control name but **must be verified on the VM** (if not, defaults still apply and optional libraries are only installable through `OPT_*` on the command line); per-component download progress and sizes; the repository list and "newer packages available" notice; skinned buttons and check boxes (they stay native Windows controls); the "newer manifest online" choice. These need the custom bootstrapper application designed in `docs/windows/CUSTOM-BA.md`.

### 10.5 Deferred / not done

- Custom bootstrapper application (WPF/C#): designed, not implemented.
- Online manifest channel (a newer `manifest.json` than the baked one): needs the custom BA; where it is hosted is undecided (section 9).
- Authenticode signing of the bundle and MSIs: no certificate; no signing step runs. The workflow output is unsigned.
- `wpmu`: no Windows build exists; the installer does not include it.
- The per-user `HKCU\Software\Classes\AppUserModelId\WaypointMU` toast key the NSIS uninstaller deleted: a per-machine MSI cannot reach other users' hives, so it is left (harmless).
- Everything in section 8 (live tests). Known unknowns until then: WixQuietExec command lines (running check, legacy uninstall), Burn InstallCondition with `OPT_*` after a Modify, Burn's SHA-512 matching the manifest's `sha512` field (the file is hashed by WiX from the same bytes), and the check box binding.


## 11. Building on GitHub (what the first real build changed)

- The workflow `windows-wix.yml` runs on every push to the branch `windows-wix` that touches `packages/windows-wix/**`, `scripts/windows-*`, `scripts/build-windows-wix.*` or the workflow itself, and by hand (`workflow_dispatch`, which GitHub only offers once the file is on the default branch). A push never attaches anything to a release: the `attach` job needs the `release_tag` input. The output is **unsigned**.
- It checks out this repository, `waypointmu/gmcpkg` at `GMCPKG_REF` and `waypointmu/waypointmu-packages`; sets up .NET 8, Go and Python; installs the `wix` tool 5.0.2 and the BootstrapperApplications, Util and UI extensions at 5.0.2; 7-Zip and `gh` are preinstalled on the runner. Artifact: `WayPointMU-Setup-windows-wix`.
- Fixes the first Windows build needed (the .wxs files compiled unchanged): the dotnet tools folder must be put on the bash PATH with `cygpath` (a `$USERPROFILE` with backslashes does not work); the runner exports `WIX` as the WiX 3 folder, so the script's executable override is now `WIX_EXE`; the copy of the MSIs into `dist` is skipped when they are already there.
- **Offline bundle.** The normal bundle is small and downloads the MSIs from `manifest.json`'s URLs (release `v<INSTALLER_VERSION>` of this repository unless `base_url` is given). Those release assets do not exist until someone attaches the MSIs, so a bundle from CI cannot install by itself yet. `WayPointMU-Setup-Offline-<version>.exe` is the same bundle (same identity and UpgradeCode, same chain and options) with every package embedded (`Compressed="yes"`, no download URLs, WebView2 bootstrapper included): about 33 MB, installs with no network. Made by `windows-manifest.py manifest --embed` (writes `gen-offline`; the manifest it writes is scratch and not released). Use it for the first VM tests.


## 12. Proven on a Windows 11 VM (2026-12-23) and what that changed

Run on an Azure Windows 11 Pro VM (clean image, WebView2 present), bundle built by CI, offline and online variants, silent (`/quiet`) runs with logs; the setup window was only looked at (screenshot of the first page).

Fixed because of the runs:
- **The setup did not start at all** (exit 0x80070057, log `Failed to load image from file ...\.ba\side.png`): the theme's images were not payloads of the bootstrapper application. They are now (`Bundle.wxs`; `logo.png` is already one of WixStdBA's).
- **The client MSI refused to install on Windows 11** (`VersionNT >= 1000` launch condition; Windows Installer reports 603 there for a process without a Windows 10 manifest). Now `VersionNT64` only; the Windows 10 check stays in the bundle.
- **Upgrade over the NSIS/Wails install**: that install's uninstall key has an empty `InstallLocation` and `DisplayVersion` 0.4.3, so it was never found. Now found by its `UninstallString` or `uninstall.exe` in the default folder and uninstalled silently by the client MSI (`LEGACYEXE`); result: one Add/Remove entry, no `WaypointMU.exe`, no old key, `%APPDATA%\WaypointMU` kept. A legacy install in a custom folder is uninstalled and the new client goes to the default folder.
- **`OPT_<library>=1` and `InstallFolder=` on the command line were ignored** (Burn: non-overridable variable). They are `bal:Overridable` now.
- **WebView2 hash drift**: the stub is embedded at build time instead of downloaded against a pinned hash (section 10.2).
- **Download sources** (first design, gone): there is nothing to download from the release any more; the setup carries the client and the tool, and the libraries come from the registry.
- The untested `build-windows-wix.ps1` was removed; the shell script is the one build (it runs on the Windows runner under Git bash).

Results (all silent, exit codes 0 unless stated): clean install (client, required and default libraries, one Add/Remove entry, shortcuts); optional libraries by `OPT_*` (mapper and vitals); online install from the test host (all MSIs fetched, hashes checked by Burn); repair (a deleted library file restored); uninstall (install folder gone, user data kept); reinstall; upgrade over the NSIS install; rollback (a library cannot be written: exit 1603, client, shortcuts and entries rolled back). The setup window renders (themed, licence page, Options/Install/Cancel).

Not done: keyboard-only walk, 150% scaling, NVDA on the setup pages, a real screen-reader pass. A client install over a *running* client (the files-in-use check) was not exercised.


## 13. Libraries come through gmcpkg (2026-12-23): this section supersedes the per-library MSI design of sections 4, 5 and 10.2

**Decision (the owner's).** The Windows installer works the way the Linux installer does. The bundle carries the client, the Windows
build of **gmcpkg** (cross-compiled from the commit pinned as `GMCPKG_REF` in `versions.env`) and the registry trust root
(`packages/WayPointMU/trust/gmcp-root-1.json`). The libraries are **not** MSIs and are not copies inside the setup: while setup runs,
gmcpkg reads the central signed registry (`waypointmu-packages`, the repository the client's Package Manager uses) and fetches the
chosen libraries. `Library.wxs`, the 13 `lib-*.msi` files, the online/offline/QA variants and the per-library download chain are gone.

**Release assets** are now `WayPointMU-Setup-<ver>.exe` (everything inside), `manifest.json` and `SHA256SUMS`. The workflow's attach
step downloads the release's current `SHA256SUMS`, removes only the lines for the two Windows files, appends its own and uploads
the result: the Linux lines are never overwritten.

**Why a custom setup window.** WixStdBA cannot draw a list that is built at run time or show progress per library from a child
program. The setup window is therefore a WiX 5 managed (out of process) bootstrapper application, `packages/windows-wix/ba`: a
WinForms program (net462, present in every Windows 10/11; DPI aware, keyboard operable, named controls for screen readers) in the
same colours as before. It keeps everything the WixStdBA version proved: the licence page, the install folder, repair, uninstall,
`/quiet` `/passive` `/log`, the Windows 10+ check, legacy NSIS migration (done by the client MSI), the WebView2 stub, rollback.

**What happens in an install** (the same code runs windowed, passive and quiet):
1. Start-up: the window reads `libs.json` (what the build knew: title, description, `requires`, group, required/default per library)
   and runs the bundled gmcpkg hidden: `source add main <registry> -trust -json`, then `search -json`. The options page lists the
   libraries that the registry answered for, with the versions it holds now. Standard libraries are locked; ticking a library
   ticks what it needs ("needed by ..." is shown on the dependency); a library another ticked one needs cannot be unticked.
2. Install: for each chosen library, requirements first, `gmcpkg install c/waypointmu/<name> -no-activate -json` into a private staging
   folder under `%TEMP%` (the same flags as `installer.lua`: `-root`, `-platform waypointmu-client -lang lua,js,tf -contained lua,js
   -yes -run`). gmcpkg resolves dependencies and checks every signature against the trust root. The progress page shows each
   library, its version and its step, with a real progress bar, and the Burn log gets gmcpkg's lines.
3. `gmcpkg verify -root <trust root>` on everything staged, then the signed files are put in `%APPDATA%\WaypointMU\libs\` (the
   data folder's own libs folder, one of the folders the client reads shipped packages from, `waypointmu/paths` `ShippedDirs`; the
   setup window is not elevated, so it can write there and Program Files it cannot). The client installs them into its package
   manager at its first start, exactly as the Linux installer hands over staged files. A record of what setup put there
   (`wpmu-setup-libs.txt`) is kept beside them.
4. Burn installs the client (and WebView2 if missing). If anything fails, or the person cancels, the files setup put in `libs\` are
   removed again and nothing is installed (no half install); the failure page shows gmcpkg's own message.
5. Uninstall removes the client, and the library files listed in the record; `%APPDATA%\WaypointMU` (worlds, settings, what the client
   installed) is kept.

**Offline.** The setup carries no copies of the libraries. If the registry cannot be reached when setup starts, the client is
installed alone, the options page and the summary say so, and the person adds the libraries from the client's Package Manager when
online. (Chosen over carrying 13 copies as a fallback: it keeps the release small, and it keeps one source of truth.) If the
registry answers and a fetch then fails, setup fails and rolls back instead of installing half of what was asked for.

**Command line.** Everything from WaypointMU (latest versions) is installed unless left out: `OPT_<library>=0` leaves one out, `LIBS=0` leaves them all out. `InstallFolder=PATH`, `OPT_<library>=1|0` (library name with `-` as `_`: `OPT_waypoint_chat=1`), `LIBS=0` (client only),
`LIBS_SOURCE=<url>` (read the libraries from another registry location: a mirror, or a test host), `LIBS_FAILTEST=1` (fail after fetching,
to prove the rollback), plus Burn's `/quiet /passive /norestart /log FILE /install /repair /uninstall`.

**Known limit (gmcpkg v0.1.0-beta3).** The gmcpkg command line cannot state that the client has the `cairn` library built in, so
`gmcpkg install` refuses the widget libraries (chat, quickbar, vitals, mapper, room, ...) with `abi_mismatch`. The Linux installer
hides this by falling back to its bundled copies. The setup window falls back to downloading the same signed file from the same
registry and letting `gmcpkg verify` check it. When gmcpkg gains flags for the ABI and built-ins the fallback can be deleted.

See `docs/windows/CUSTOM-BA.md` for the application's structure.


### 13.1 Proven on the Windows 11 VM (2026-12-23, build of commit e3ffcbe)

Clean silent install (22 s, real public registry, 6 libraries, `gmcpkg verify` of what landed exit 0, client MSI installed); windowed
install by keyboard only with screenshots of every page; optional library with a dependency pulled in (Waypoint Room pulls
waypoint-contrib, layout-core, waypoint-art-kit, shown as "needed by"); the client's first start installs every library from
`libs\` and its Package Manager lists them with the right versions; registry unreachable (hosts-file block): client installed alone with a
clear message, in the window and silent; forced failure after fetching (`LIBS_FAILTEST=1`): exit 1603, nothing installed; failure at the
client step (bad install folder) after the libraries were put in `libs\`: Burn rolls the client back and the setup removes the libraries
and the record again; `OPT_waypoint_chat=1` on the command line; repair; uninstall keeps `%APPDATA%\WaypointMU` user data and removes the
libraries setup added; reinstall; upgrade over the released NSIS client (one Add/Remove entry afterwards, user data kept, the old
uninstaller gone). Evidence: `~/mush/qa/vm-windows-gmcpkg-20261223/evidence`.

### 13.2 Not proven

150% display scaling and NVDA were not run (the window is per-monitor DPI aware and every control has an accessible name, but nobody
has looked at it at 150% or listened to it). A fetch that fails half way through (rather than at the start, or by the forced test) is
covered by the same code path as the forced failure but was not provoked with a real network cut. The libraries are not carried, so a
machine without network gets the client only (by design). The gmcpkg `abi_mismatch` fallback (13, "Known limit") is a workaround until gmcpkg learns the client's built-ins.

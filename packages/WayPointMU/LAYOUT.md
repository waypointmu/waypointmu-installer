# Where WayPointMU keeps and finds its files

A survey of what the code does today (wpmu, the WaypointMU Client, the shared
`waypointmu/paths` and `waypointmu/pkg` packages, wpmu's `install.sh`, the client's
`install.sh`, NSIS installer and Makefile), the inconsistencies found, and a proposed
single scheme. Nothing here is implemented yet except where marked.

Sources: `waypointmu/paths/paths.go`, `waypointmu/pkg/{shipped,libs,developer}.go`,
`wpmu/internal/{update,client}/*.go`, `wpmu/install.sh`, `wpmu/docs/INSTALL.md`,
`waypointmu-client/{Makefile,build/**}`.

## 1. What is settled and consistent

One **data folder**, shared by both programs (`paths.DataDirFor`):

| macOS, Linux | Windows | override |
|---|---|---|
| `~/.wpmu` | `%APPDATA%\WaypointMU` | `$WPMU_HOME` |

It holds `lib/<id>/<version>/` (the unpacked signed libraries), `libs.lock`, `gmcpkg/`,
`cache/`, `config.json`, `state.json`, `client.json`, `layouts/`, `lua/`, `js/`,
`worlds.tf`, `squatter/`, `logs/`. Startup files: `~/.tfrc` (or `~/tfrc`) and `~/.wpmurc`
(Windows: `%USERPROFILE%\.tfrc`, `<data>\wpmurc.tf`, `<data>\clientrc.tf`).

macOS deliberately uses `~/.wpmu`, not `~/Library/Application Support`.

## 2. What is not consistent

### 2.1 Where the programs go

| | wpmu (terminal) | WaypointMU Client |
|---|---|---|
| Linux, user | `~/bin/wpmu` (`install.sh`) | `~/.local/bin/WaypointMU` (`install.sh`) |
| Linux, global | `/usr/local/bin/wpmu` | none (no global install exists) |
| deb / rpm | `/usr/bin/wpmu` | none |
| macOS | `~/bin/wpmu`, or Homebrew Cellar | `WaypointMU.app` (wherever it is dropped) |
| Windows | zip, unpack anywhere; no self-update | NSIS: `%ProgramFiles%\<company>\<product>` (admin) |

The two programs install into different user directories on the same machine, and
`~/bin` is on `PATH` only if it already existed at login, whereas `~/.local/bin` is the
XDG convention and is on `PATH` on current Ubuntu and Fedora when it exists.
`wpmu/docs/INSTALL.md` still says the user library is `~/lib/wpmu`; the code moved it to
`~/.wpmu/lib/wpmu` (`installmove.go`).

### 2.2 Where wpmu finds its own scripts (`wpmu/` folder: `startup.tf`, `layout.tf`, ...)

In order (`glue.go gtfLibDir`, `update.FindLibDir`):

1. `$WPMU_LIBDIR` (developer mode only)
2. an installed library whose **`install.json` exists and says the same version as the
   program**: `<exe>/../lib/wpmu`, `<exe>/../lib/gtf`, `~/.wpmu/lib/wpmu`, `~/lib/wpmu`,
   `~/lib/gtf`, `/usr/local/lib/wpmu`, `/usr/lib/wpmu`
3. `<exe>/../share/waypointmu/libs/wpmu-lib`

`install.json` (`update.Record`: scope, bindir, libdir, version, managed_by) is written by
`install.sh`. **An install made by another installer, ours included, has none, so step 2
rejects the folder.** This follows from reading `gtfLibDir` and `installedLib`; I could not
confirm it at run time because headless mode does not load those scripts, so it needs a
check against the real front end. The same file also decides whether `/update` may replace
the program (`Record.IsManaged`, `IsSystemPath`, `IsBrewPath`).

A comment in `FindLibDir` says wpmu "uses the copy embedded in the binary" when none is
found. Nothing is embedded (only two art files); `INSTALL.md` says libraries are never
compiled in. The comment is stale.

### 2.3 Where the signed libraries (tf-lib, cairn-tf, help, object-editor) are found

Two mechanisms that are easy to confuse:

* **Installed libraries**: `<data>/lib/<id>/<version>/`, recorded in `<data>/libs.lock`,
  checked against the lock at every start. Downloaded by `wpmu --fetch-libs` or the
  first-run prompt.
* **Shipped libraries** (commit `e98eddd`, 9 Dec): signed `.mudcpk` files that came with the
  program. At start, anything missing or older in the data folder is installed from them,
  with no network and no question. Looked for in (`pkg.ShippedDirs`):

  | folder, relative to the program | meant for |
  |---|---|
  | `<exe>/libs` | Windows install folder, a build run in place, an unpacked archive |
  | `<exe>/../Resources/libs` | macOS, inside `WaypointMU.app` |
  | `<exe>/../share/waypointmu/libs` | Linux and BSD: `/usr/share/...` for a package, `/usr/local/share/...` global, `~/.local/share/...` for a user install |
  | `$WPMU_SHIPPED` | development |

  Verified in a container: with the programs in `~/.local/bin` and the `.mudcpk` files in
  `~/.local/share/waypointmu/libs`, the first start installs all three into
  `~/.wpmu/lib/<id>/<version>/` and `wpmu --libs` finds them.

Documentation drift: `INSTALL.md` says downloads go to `~/.wpmu/libs` (the code uses
`~/.wpmu/lib/<id>/<version>`) and that `$TFLIBDIR` works "as TinyFugue" (the code ignores it
outside developer mode, and says so).

### 2.4 Two sets of records

wpmu's `install.json` (in its library folder) and lsinst's record
(`~/.local/state/lsinst/records/org.waypointmu.json`). They describe the same install and
neither knows of the other. wpmu's `/update -y` replaces the program and its library folder
in place, so lsinst's per-file list goes stale after an update.

### 2.5 Smaller things found on the way

* The client is built as `WaypointMU` with a desktop file `Exec=WaypointMU` and icons named
  `WaypointMU`. Our package installs it as `waypointmu-client`, which is why the icons landed
  under two names (`waypointmu.png`, `WaypointMU.png`). One name should be used everywhere.
* Windows: `wpmu` cannot update itself in place (`ErrWindows`); the client installer is
  per-machine only (`REQUEST_EXECUTION_LEVEL admin`).

## 3. Proposed scheme

Principles: the data folder stays as it is and is the only thing both programs write; a
program finds read-only things it shipped with *relative to its own executable*; the same
names on every platform where possible; everything that decides a location lives in one
place (`waypointmu/paths`) and is tested for each OS by passing `GOOS` in (it already can).

### 3.1 Programs

| | user | everyone |
|---|---|---|
| Linux | `~/.local/bin` (both programs) | `/usr/local/bin` |
| macOS | client `~/Applications/WaypointMU.app` (or `/Applications`); wpmu `~/.local/bin` with a `PATH` block | `/Applications`, `/usr/local/bin` |
| Windows | `%LOCALAPPDATA%\Programs\WaypointMU` | `%ProgramFiles%\WaypointMU` |
| package manager | | `/usr/bin` (unchanged) |

### 3.2 Scripts that belong to the program (wpmu's `wpmu/` folder)

`<data>/lib/wpmu` for a user install (as now), `/usr/local/lib/wpmu` global,
`/usr/lib/wpmu` packages. Found by the existing `FindLibDir` order. To work with any
installer, the **`install.json` requirement is replaced by a rule that does not depend on
who installed it**: accept a library folder whose `wpmu/startup.tf` exists and whose
`VERSION` file (shipped inside the folder) equals the program's version.

### 3.3 Shipped libraries

Keep the three program-relative folders unchanged and add one more, tried first:

> `<data>/libs` , the same folder name `libs` as beside the program on Windows

so a user install can put the `.mudcpk` files in `~/.wpmu/libs` and nothing has to live
under `~/.local/share`. It is a single line in `pkg.ShippedDirs`. The folders, per
platform and scope:

| | shipped libraries |
|---|---|
| Linux user | `~/.wpmu/libs` |
| Linux global | `/usr/local/share/waypointmu/libs` |
| package | `/usr/share/waypointmu/libs` |
| macOS | `WaypointMU.app/Contents/Resources/libs`; `~/.wpmu/libs` for wpmu |
| Windows | `<install folder>\libs`; `%APPDATA%\WaypointMU\libs` for wpmu |

### 3.4 One resolver

Add `paths.ShippedDirs(env)` and `paths.ProgramDirs(env)` beside `DataDirFor`, with the
`Env{GOOS, Home, Getenv, Exe}` already used for tests, and make both programs call them
instead of each rebuilding the list. One table-driven test per OS then covers the contract,
and the installer's layout can be checked against the same function.

### 3.5 Records and updates

The installer's script writes wpmu's `install.json` (a generic `ctx:write_file` in lsinst;
the content is WayPointMU's business and lives in `installer.lua`), so wpmu's `/update`
still works. `/update` remains the way these installs update (policy `self`); lsinst's
record is the uninstall manifest and removes by recorded path, tolerating files an update
replaced.

## 4. What the installer needs

In `installer.lua` (product knowledge, no framework change): the layout above per scope, the
shipped-library destination, `install.json`, one binary name.

In lsinst (generic): `ctx:write_file{ to, content }` for files whose content the script
generates; `ctx.os` so one script can choose per platform; per-OS layout presets if lsinst is
ever built for macOS or Windows (its runtime is pure Go and cross-compiles; the graphical
wizard is cgo and would need its own build). Today lsinst is Linux only; Windows keeps the NSIS
installer and macOS the app bundle, and both must honour 3.3.

## 5. Decisions needed

1. Shipped libraries: add `<data>/libs` (3.3, one line in `waypointmu/pkg`), or put the
   programs under `~/.wpmu/bin` so `../share/waypointmu/libs` lands inside `~/.wpmu`, or leave
   `~/.local/share/waypointmu/libs`?
2. User program directory: `~/.local/bin` for both programs (changes `wpmu/install.sh` from
   `~/bin`)?
3. Windows: per-user install by default (`%LOCALAPPDATA%\Programs`) with per-machine as the
   alternative, or keep per-machine only?
4. Updates of installer-made copies: keep `/update` (recommended), or have the installer own
   them?
5. wpmu's library folder: replace the `install.json` requirement by the `VERSION` file rule
   in 3.2?

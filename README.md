# waypointmu-installer

`WayPointMU-Setup`: one self-extracting file that installs the WayPointMU terminal client (`wpmu`), the WayPointMU
desktop client, and their signed libraries (TinyFugue library, cairn-tf, help, the Object Editor) on Linux x86-64.

It opens a graphical wizard when you double-click it, a full-screen text wizard when you run it in a terminal, and
installs with no questions when you give it `--yes`. This repository builds that file from released parts and holds
everything specific to WayPointMU (`packages/WayPointMU/installer.lua`). The installer framework itself is
[lsinst](https://github.com/waypointmu/lsinst) and knows nothing about WayPointMU.

macOS: the desktop client has its own disk image on the
[client's releases](https://github.com/waypointmu/waypointmu-client/releases). Windows has a setup of its own, built here
from the same pins; see [Windows installer](#windows-installer-not-yet-run). `WayPointMU-Setup` is Linux only.

## Contents

- [Installing it](#installing-it)
  - [Ways to run it](#ways-to-run-it)
  - [Unattended](#unattended)
  - [After installing](#after-installing)
  - [Running it again: update, repair, change](#running-it-again-update-repair-change)
- [Uninstalling](#uninstalling)
  - [What is removed, and what is kept](#what-is-removed-and-what-is-kept)
  - [Checking an uninstall](#checking-an-uninstall)
- [Testing it](#testing-it)
  - [Reporting a problem](#reporting-a-problem)
  - [Known issues in this beta](#known-issues-in-this-beta)
  - [Trying it on a throwaway desktop (Docker)](#trying-it-on-a-throwaway-desktop-docker)
- [Working on it](#working-on-it)
  - [What it is made of](#what-it-is-made-of)
  - [Building](#building)
  - [Taking newer parts, and releasing](#taking-newer-parts-and-releasing)
  - [Where the other things are made](#where-the-other-things-are-made)
- [Windows installer (not yet run on Windows)](#windows-installer-not-yet-run-on-windows)
- [License](#license)

---

## Installing it

1. Download it from the [releases page](https://github.com/waypointmu/waypointmu-installer/releases) (these are betas, so
   they are marked pre-release): either `WayPointMU-Setup`, or `WayPointMU-Setup.tar.gz` (the same file in a tarball,
   which keeps it executable). Optionally check it against `SHA256SUMS` on the same page: `sha256sum -c SHA256SUMS`.
2. Make it executable (once, if you took the bare file), and run it.

```sh
chmod +x WayPointMU-Setup
./WayPointMU-Setup                  # the text wizard (or the graphical one, if started from a desktop)
```

Or in one go from a terminal (this is the current alpha; see the releases page for newer ones):

```sh
curl -fLO https://github.com/waypointmu/waypointmu-installer/releases/download/v0.4.0-alpha.2/WayPointMU-Setup \
  && chmod +x WayPointMU-Setup && ./WayPointMU-Setup
```

```sh
curl -fL https://github.com/waypointmu/waypointmu-installer/releases/download/v0.4.0-alpha.2/WayPointMU-Setup.tar.gz | tar xz \
  && ./WayPointMU-Setup
```

### Ways to run it

| How you run it | What you get |
|---|---|
| double-click it in a file manager | the graphical wizard (your file manager may ask you to allow running it) |
| `./WayPointMU-Setup` | the full-screen text wizard |
| `./WayPointMU-Setup --gui` | the graphical wizard, from a terminal |
| `./WayPointMU-Setup --front plain` | one question per line (works anywhere, over `ssh` too) |
| `./WayPointMU-Setup --yes` | no questions: the defaults, for you only |

### Unattended

For scripts and for testing:

```sh
./WayPointMU-Setup --yes                                  # you only, the recommended components
./WayPointMU-Setup --yes --component tui                  # the terminal client and the libraries it needs
./WayPointMU-Setup --yes --exclude lib-object-editor      # leave one thing out
./WayPointMU-Setup --yes --offline                        # use the libraries inside the file, fetch nothing
./WayPointMU-Setup --yes --prefix ~/apps/waypointmu --no-add-path
sudo ./WayPointMU-Setup --yes --scope global              # everyone, under /usr/local
./WayPointMU-Setup --dry-run --json                       # show what would happen and change nothing
./WayPointMU-Setup --help                                 # every option
```

Everything is ticked by default (`--yes`, the text wizard and the graphical wizard alike); a library marked
"required" cannot be unticked, and what a ticked item needs is ticked with it and shown as "needed by ..." (unticking
something another ticked item needs is refused). To leave something out, `--exclude <id>` (the one flag; there are no
`--without` / `--no-<id>` flags), or untick it in a wizard. `--component <id>` instead installs only what you name and
what it needs.

| Component id | What | For | Default | Needs |
|---|---|---|---|---|
| `tui` | wpmu, the terminal client | | on | the core libraries |
| `gui` | the desktop client (needs a display) | | on | the core libraries |
| `lib-tf-lib`, `lib-cairn-tf` | the TinyFugue library, WayPointMU's TF boot layer | both | required | |
| `lib-help` | help topics | both | on | |
| `lib-object-editor` | the Object Editor | desktop client only | on | `gui` |
| `lib-layout-core`, `lib-waypoint-art-kit` | what the widgets are built on | desktop client only | on | `gui` |
| `lib-waypoint-chat`, `-quickbar`, `-vitals`, `-mapper`, `-contrib`, `-room`, `-favlayouts` | the desktop client's widgets | desktop client only | on | `gui`, `lib-layout-core`, `lib-waypoint-art-kit` |
| `lib-<name>` for any other package the repository offers (today `lib-mudlet-lua`) | found online | the program(s) the package's targets name | on | `gui` or `tui` when it is for one program only |

A package the repository lists for neither program on this machine, or one replaced by another
(`c/waypointmu/object-editor`, replaced by the Object Editor), is not offered, and the log says why. The libraries the clients
have built in (`cairn-js`, `cairn-lua`) are never installed from the repository.

### Latest and the offline copies

With a connection (and `update_libs` on, the default) the wizard shows the newest version the signed registry has
and installing fetches it with gmcpkg, which resolves what each package needs, and every package it brings is installed,
dependencies first. If that fails for a library this installer carries a copy of, the copy is used (the log says so);
with `--offline` or `--opt update_libs=false` the copies are used and nothing else is offered. A package found online
with no copy here that cannot be installed is skipped with a warning, never failing the install.

Known limit: the gmcpkg in this installer predates the host-abi profile, so the registry refuses the widget libraries
that need cairn (`abi_mismatch`: "cairn-js is built for cairn 18, which this host does not have") and the installer falls back
to the carried copies for them (which are the newest today). They are the newest version only while the copies are
refreshed with each release. A gmcpkg with the host-abi branch fixes it (bump `GMCPKG_REF`); nothing else here changes.
Every decision (selected, pulled in because, skipped because) is in the install log, `~/.cache/lsinst/org.waypointmu.log`.

### After installing

Open a *new* terminal and type `wpmu`. The installer adds `~/.local/bin` to your `PATH` in a
marked block in `~/.profile` and `~/.bashrc` (or the equivalent for zsh and fish); a terminal that was already open
needs `source ~/.bashrc`. The desktop client is in your application menu as WaypointMU, or `waypointmu-client`.

### Running it again: update, repair, change

When WayPointMU is already installed (for you, or for everyone), running the installer again does not start over: it
opens on a page that says what is installed (version, for whom, where) and offers

| | |
|---|---|
| **Update to X** (this installer is newer) / **Repair** (the same version) / **Reinstall X** (this one is older) | puts this installer's version in place, keeping the choices you made the first time: no questions, only a review |
| **Change what is installed** | the wizard again, starting from what you chose (add the desktop client, drop a library, move it...) |
| **Uninstall** | removes it ([details](#uninstalling)) |

This is the same in the graphical wizard, the full-screen text wizard and `--front plain`. With `--yes` there are no
questions: it installs over what is there from the flags and the defaults, as before.

## Uninstalling

You need the `WayPointMU-Setup` file again (the one you installed with, or any release of it from the
[releases](https://github.com/waypointmu/waypointmu-installer/releases)); an install keeps a record of what it put
where, and the installer reads it to take everything out.

**In a wizard**: run `WayPointMU-Setup` again (double-click it, or `./WayPointMU-Setup`), choose **Uninstall** and
confirm. It shows the progress and says when it is done.

**From the command line**:

```sh
./WayPointMU-Setup list                                  # what is installed: id, version, scope
./WayPointMU-Setup uninstall                             # asks first
./WayPointMU-Setup uninstall --yes                       # no questions
sudo ./WayPointMU-Setup uninstall --yes --scope global   # an install for everyone
```

Without `--scope` it looks for your own install first and then the system's; `sudo` is needed for one made with
`--scope global`. (`--app org.waypointmu` is accepted, and is what the older beta needs.)

### What is removed, and what is kept

Removed:

- the programs (`wpmu`, `waypointmu-client`) and wpmu's scripts in `~/.local/lib/wpmu`;
- the libraries the installer put in `~/.wpmu/pkgs` (it runs `wpmu --uninstall-libs` for them first), so the package
  index `~/.wpmu/packages.json` is left empty;
- the application-menu entry, the Desktop shortcut and the icons;
- the `PATH` lines it added to `~/.profile`, `~/.bash_profile` or `~/.bashrc` (or the zsh and fish equivalents),
  between the `# >>> lsinst path >>>` and `# <<< lsinst path <<<` markers. Your own lines are not touched;
- the install record.

Kept, because it is yours: everything else in `~/.wpmu` (settings, saved worlds, your scripts, history, and your own
copies of library files in `~/.wpmu/lib`). To remove those too, once you are sure: `rm -rf ~/.wpmu` (and
`rm -rf ~/.cache/lsinst`, the installer's download cache).

### Checking an uninstall

After an uninstall, nothing of the installer's should be left. These should all print nothing, or "No such file":

```sh
ls ~/.local/bin/wpmu ~/.local/bin/waypointmu-client 2>&1
ls ~/.local/share/applications/WaypointMU.desktop ~/Desktop/waypointmu.desktop 2>&1
ls ~/.local/lib/wpmu 2>&1            # the scripts folder is gone too
ls ~/.wpmu/pkgs                      # empty: the libraries are gone, your settings in ~/.wpmu stay
grep -n "lsinst path" ~/.profile ~/.bash_profile ~/.bashrc ~/.zprofile ~/.zshrc 2>/dev/null
./WayPointMU-Setup list              # no org.waypointmu line
command -v wpmu                      # in a new terminal: not found
```

A global install can leave `/usr/local/share/waypointmu` (an empty package index and an empty `pkgs` folder, which
wpmu made); it is harmless and `sudo rm -rf` it if you like. `/usr/local/bin` and the other shared folders are never
removed. Please report anything else that is left behind.

Where everything goes is in [`packages/WayPointMU/LAYOUT.md`](packages/WayPointMU/LAYOUT.md); what the installer does,
option by option, in [`packages/WayPointMU/README.md`](packages/WayPointMU/README.md).

---

## Testing it

This is a beta. The most useful things to try, on any distribution you have:

1. **A user install with the defaults**, by double-click and from a terminal (`./WayPointMU-Setup`). Then, in a new
   terminal, `wpmu` starts without errors, and `wpmu --paths` and `wpmu --libs` show libraries under `~/.wpmu/pkgs`.
2. **The desktop client** starts from the menu. Connect to a MU\* you have a character on. With a MUSH (PennMUSH,
   CobraMUSH, TinyMUX, TinyMUSH, RhostMUSH...) the Object Editor button appears in the top bar, or type `/objedit`; `Ctrl-T`
   in it opens an object (`me`, `here`, `#123`).
3. **A global install** (`sudo ... --scope global`), then use `wpmu` from a *different* account: it should find the
   libraries in `/usr/local/share/waypointmu` without copying them into that account's home.
4. **Run the installer a second time**: it should offer [update/repair, change and uninstall](#running-it-again-update-repair-change)
   in the graphical, text and `--front plain` wizards. Try **Repair** after deleting `~/.local/bin/wpmu`, and
   **Change** (add or drop a component).
5. **Uninstall** ([how](#uninstalling)), then run the [checks](#checking-an-uninstall): the programs, the menu entry and
   Desktop shortcut, the libraries and the `PATH` lines should be gone, and your settings in `~/.wpmu` should still be
   there. Then install again and check that works too (a reinstall after an uninstall is a fresh install).
   Try it for a user install and for a global one (`sudo`), and after installing only the terminal client
   (`--component tui`).
6. **Offline**: `--offline`, and with the network off.

### Upgrading over an older install

Run the new `WayPointMU-Setup` over the old one: it is the same install, replaced in place.

* **What it replaces:** the programs (`~/.local/bin/wpmu`, `waypointmu-client`), wpmu's scripts (`~/.local/lib/wpmu`),
  the menu entry, icons and Desktop shortcut, and it adds the new signed libraries to `~/.wpmu/pkgs` and `packages.json`.
* **What it never touches:** your worlds, settings, `gmcpkg/state.json`, widget layouts, history and `~/.wpmurc`. An
  uninstall leaves them too. `test/upgrade-native.sh` checks this byte for byte.
* **A running WayPointMU stops the upgrade** (the installer says so and changes nothing). Quit it and run setup again, or
  tick "Close WayPointMU if it is running" (`--opt stop_running=true`), which asks it to close and waits; it never kills.
* **Newer releases than the ones inside the installer:** a terminal run tells you and asks; the graphical one has the
  "Which versions of the clients" option; `--opt source=auto` takes the newer without asking, `--opt source=bundled` never looks.

### Reporting a problem

Open an [issue](https://github.com/waypointmu/waypointmu-installer/issues) with:

```sh
./WayPointMU-Setup --version
cat /etc/os-release | head -3; echo "$XDG_SESSION_TYPE $XDG_CURRENT_DESKTOP"
cat ~/.cache/lsinst/org.waypointmu.log          # why an install failed or a double-click did nothing
wpmu --paths                                     # where wpmu looks, if the problem is after the install
```

and what you did, what you expected and what happened (a screenshot helps for the graphical wizard or the client).
Problems in the clients themselves belong in [waypointmu-client](https://github.com/waypointmu/waypointmu-client/issues)
and [wpmu](https://github.com/waypointmu/wpmu/issues); if you are not sure, here is fine.

### Known issues in this beta

* A terminal that was open before the install does not have `wpmu` on its `PATH` until you open a new one or run
  `source ~/.bashrc`.
* In the desktop client `Ctrl-E` from the terminal input line does not open the Object Editor; `/objedit` and
  `View > Object Editor` do.
* Only x86-64 is built. Wayland sessions have had little testing.

### Trying it on a throwaway desktop (Docker)

Nothing to install on your machine but Docker. The same checks, in a clean Ubuntu:

```sh
# the unattended tests (user and global installs, a second run, uninstall, the PATH check), as a plain account / root,
# and the second-run page (needs python3)
docker run --rm --platform linux/amd64 -v "$PWD/dist:/dist:ro" -v "$PWD/test:/t:ro" ubuntu:24.04 sh -c \
  'apt-get update -qq && apt-get install -y -qq python3 >/dev/null; useradd -m tester;
   install -m755 /dist/WayPointMU-Setup /opt/WayPointMU-Setup;
   /t/unattended.sh user && /t/unattended.sh global && su tester -c /t/maintenance.sh'
```

(`dist/WayPointMU-Setup` is what `scripts/build.sh` makes; to test a downloaded release instead, put the file in `dist/`.)

For the graphical wizard and the desktop client you want a real desktop. This starts a KDE (or `xfce`, `openbox`)
desktop you connect to with any RDP client, with the installer on its Desktop and in `~/Downloads`:

```sh
test/desktop/run.sh kde                              # uses dist/WayPointMU-Setup
test/desktop/run.sh kde ~/Downloads/WayPointMU-Setup # or the file you downloaded
sdl-freerdp /v:127.0.0.1:3389 /u:abc /p:abc /cert:ignore /size:1280x800 /dynamic-resolution   # or xfreerdp, or mstsc
docker rm -f wpmu-installer-desktop                  # when you are done
```

Log in as `abc` / `abc`, double-click the installer on the Desktop, and try the list above. (On an Apple-silicon Mac the
container is x86-64 under emulation: slow, and KDE's window manager may crash once at start; that is the emulation.)

`test/gui-install.sh` runs the graphical parts of an install under `xvfb-run` and is what CI uses; it also checks that
the desktop client adopts the Object Editor and `wpmu` leaves it alone.

---

## Working on it

### What it is made of

`versions.env` names each part, and a release of this repository bakes exactly those:

| Part | From |
|---|---|
| the framework: `lsinst` (console) and `lsinst-gui` (the wizard) | a release of [`waypointmu/lsinst`](https://github.com/waypointmu/lsinst) |
| `wpmu` and its scripts | a release of [`waypointmu/wpmu`](https://github.com/waypointmu/wpmu) |
| the desktop client | a release of [`waypointmu/waypointmu-client`](https://github.com/waypointmu/waypointmu-client) |
| `gmcpkg`, the package tool the installer carries | built from the commit named in `versions.env` ([`gmcpkg`](https://github.com/waypointmu/gmcpkg)) |
| seed libraries and the trust root | [`waypointmu/waypointmu-packages`](https://github.com/waypointmu/waypointmu-packages) (each signature is checked against the root) |

```
versions.env                      the pins
scripts/build.sh                  fetch the parts, verify them, bake dist/WayPointMU-Setup
packages/WayPointMU/installer.lua the script: components, libraries, options, theme, hooks
packages/WayPointMU/LAYOUT.md     where files go, how wpmu finds them
packages/WayPointMU/trust/        the public root the libraries are verified against
test/unattended.sh                user / global install, second run, uninstall, PATH, run inside a distro container
test/maintenance.sh               a second run: the update/repair/change/uninstall page, repair, uninstall (python3)
test/gui-install.sh               the desktop client and Object Editor install, under a display
test/desktop/                     the KDE-over-RDP desktop for trying it by hand (run.sh)
.github/workflows/release.yml     build, test, and publish on a tag
```

Everything WayPointMU-specific stays in `installer.lua`; `lsinst` has a test that fails if it learns the product's name.
How a script is written (`installer.component`, `ctx:write_file`, `ctx:at_uninstall`, the hooks) is in lsinst's
[`docs/SCRIPTING.md`](https://github.com/waypointmu/lsinst/blob/main/docs/SCRIPTING.md).

### Building

Needs Linux, `gh` (logged in: `gh auth login`, or `GH_TOKEN` set), `go`, `tar`, and checkouts of `gmcpkg` and
`waypointmu-packages` beside this folder (or `GMCPKG_SRC` / `PACKAGES_DIR`):

```sh
git clone https://github.com/waypointmu/gmcpkg ../gmcpkg
git clone https://github.com/waypointmu/waypointmu-packages ../waypointmu-packages
scripts/build.sh            # the result is dist/WayPointMU-Setup, with SHA256SUMS and CONTENTS.txt
```

On a Mac, or any machine without a recent Go (gmcpkg needs the Go its `go.mod` names, 1.27 at the moment), run it in
a container (the baker is the Linux `lsinst`; the checkouts above sit beside this folder):

```sh
docker run --rm -e GH_TOKEN="$(gh auth token)" -e GOFLAGS=-buildvcs=false -v "$PWD/..:/w" -w /w/waypointmu-installer \
  golang:1.27 sh -c 'apt-get update -qq && apt-get install -y -qq gh >/dev/null && scripts/build.sh'
```

Two builds of the same pins do the same thing but are not guaranteed to be byte-identical; the checksum that counts is
the one published with a release.

Each downloaded release is checked against its `SHA256SUMS` (or the digest GitHub recorded for it), the libraries'
signatures are checked against `trust/`, and the script's version lines are set from the pins.

### Taking newer parts, and releasing

1. A part has a new release (a tag on its repository, with its CI done): change its line in `versions.env`; for a library,
   change `SEED_LIBS` too (the file must be in `waypointmu-packages/packages/`). Keep `installer.lua`'s seed names in step.
2. `scripts/build.sh`, then run the tests above.
3. Set `INSTALLER_VERSION` in `versions.env` (the installer's own version: what an install records, and what the
   "update" offer compares), commit, push, and tag it:

```sh
git tag v0.3.1-beta.8 && git push origin v0.3.1-beta.8     # v<INSTALLER_VERSION>
```

CI (`.github/workflows/release.yml`) builds the installer from the pins, runs `test/unattended.sh user`,
`test/maintenance.sh` and `test/gui-install.sh` under xvfb, and publishes `WayPointMU-Setup`, `SHA256SUMS` and `CONTENTS.txt` on the release
(a tag with a dash is a pre-release). Run by hand from the Actions tab it builds and tests and keeps the file as an
artifact. Every part is public, so no secrets are needed.

### Where the other things are made

* Libraries (`tf-lib`, `cairn-tf`, `help`, `object-editor-client`) are built, signed and published by
  [`package-sources`](https://github.com/waypointmu/package-sources) into
  [`waypointmu-packages`](https://github.com/waypointmu/waypointmu-packages). This repository only carries a copy.
* The clients are released from their own repositories by their own tags.
* The installer framework is [lsinst](https://github.com/waypointmu/lsinst); a framework problem (the wizard, `PATH`
  handling, the install record) is fixed there and picked up by changing `LSINST_TAG`.

## Windows installer (not yet run on Windows)

`WayPointMU-Setup-<INSTALLER_VERSION>.exe`, an NSIS setup (`packages/windows/WayPointMU.nsi`, built by
`scripts/build-windows.sh`, run by `.github/workflows/windows.yml`). It has been built end to end on a Mac
(`makensis`, `7z`, the real client release and the signed registry), and the setup's contents and checksum were checked.
It has **not been installed or run on Windows** yet: that is the test that remains.

**Inputs** (all from `versions.env`, which is the single source for both installers): the client's Windows program from
the release `CLIENT_TAG` of waypointmu-client (checked against that release's `SHA256SUMS`); the libraries named in
`SEED_LIBS` from a `waypointmu-packages` checkout, each verified with `gmcpkg` (built from `GMCPKG_REF`) against the
trust root, which must equal `packages/WayPointMU/trust/gmcp-root-1.json`; and `INSTALLER_VERSION` for the version shown
in Add/Remove Programs. The script prefers a release asset `WaypointMU-<version>-windows-amd64.exe`; the client's CI
does not publish one yet, so it falls back to unpacking `WaypointMU.exe` (installed as `waypointmu-client.exe`) from the release's
`WaypointMU-<version>-windows-amd64-setup.exe` with `7z`.

**What it installs** (per machine, so it asks for administrator rights): `waypointmu-client.exe` and `uninstall.exe` in
`C:\Program Files\itsnotyoutoday\WaypointMU`; the signed libraries in `...\libs`, where the client finds them
and installs the ones missing from the user's own folder `%APPDATA%\WaypointMU` at its first start, offline (setup runs
elevated, so it does not write there itself); Start menu and desktop shortcuts; the Add/Remove Programs entry (same key
as the older Wails-made setup, so that is upgraded in place, in the folder it was installed in). The WebView2 runtime is
fetched from Microsoft (signature checked) only if it is missing. There is no `wpmu` on Windows: the terminal client is
released for Linux only.

**Upgrading and closing:** running the setup over an install replaces the program and clears and refills `libs`, and
leaves `%APPDATA%\WaypointMU` alone. If WaypointMU is running, setup (and the uninstaller) ask you to close it and
retry; silently they stop with exit code 5. The uninstaller removes only the files setup put there and leaves user data.

**Silent:** `WayPointMU-Setup-<version>.exe /S` (add `/D=C:\where`, last, to choose the folder).

**Building:** `gh`, `go`, `makensis` (and `7z` for the fallback), the `gmcpkg` and `waypointmu-packages` checkouts as
for Linux, then `scripts/build-windows.sh`; the result is `dist/WayPointMU-Setup-<version>.exe` with a `.sha256` file.
Run it from Actions, workflow **windows** (manual only: it never starts on a push or a tag). The setup is kept as the
artifact `WayPointMU-Setup-windows`; give `release_tag` (an existing release of this repository) to attach it there too.

**Untested:** the whole build in CI; installing, upgrading over a Wails-made install, the running-program check, the
uninstaller and the WebView2 step on real Windows; shortcuts and the registry entry. A release build of the setup is code-signed
(SmartScreen may still warn while the publisher is new). The client's self-update does not use this file (it only updates the macOS disk image so far).

**WiX successor.** `packages/windows-wix/` is a WiX 5 Burn bundle that replaces this NSIS setup. It is **one file**,
`WayPointMU-Setup-<ver>.exe`, holding the client MSI, a setup window of its own (a managed bootstrapper application), the Windows
build of **gmcpkg** and the registry trust root. As on Linux, the libraries are not packaged: while setup runs, gmcpkg (hidden behind
the setup window) reads the central signed registry, the window lists what it holds with the dependencies, and the chosen libraries
are fetched, signature-checked and handed to the client (`%APPDATA%\WaypointMU\libs`). Every c/waypointmu/* library is selected by default: `OPT_<library>=0` leaves one out, `LIBS=0` leaves all out,
`LIBS_SOURCE=<url>`. Design and why: `docs/windows/REQUIREMENTS.md` section 13 (`scripts/build-windows-wix.sh`,
`.github/workflows/windows-wix.yml`).

## License

GPL-3.0-or-later, like the clients. See `LICENSE`. lsinst, the framework, is MIT.

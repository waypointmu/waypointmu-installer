# Where WayPointMU keeps and finds its files

This is the layout the installer produces and wpmu, the desktop client and the package tool read. `wpmu --paths` prints
the same for a real machine; `wpmu/docs/INSTALL.md` is the user's version.

## Where things go

| | for you | for everyone (`--scope global`) |
|---|---|---|
| programs (`wpmu`, the desktop client) | `~/.local/bin`, or the folder you pick | `/usr/local/bin` |
| wpmu's own scripts, one copy for the program's version | `~/.local/lib/wpmu` (`wpmu/`, `docs/`, `VERSION`, `install.json`) | `/usr/local/lib/wpmu` |
| signed libraries | `~/.wpmu/pkgs/<id>/<version>` | `/usr/local/share/waypointmu/pkgs/<id>/<version>` |
| settings for everyone | | `/etc/wpmu/common.rc`, root-owned, mode 0644, kept on uninstall |
| data folder (settings, saved worlds, your own copies) | `~/.wpmu`, also the wizard's default install location | `~/.wpmu` per account |

Programs go in `~/.local/bin` as a suggestion: the wizard lets you choose. The scripts folder is found by its place
next to the program (`../lib/wpmu`) and confirmed by its `VERSION` file, so a program moved with its folder still works.

## How wpmu finds things

- **Startup files** overlay: system (`/etc/wpmu/common.rc`, `/etc/wpmurc`, `/etc/wpmu/tui.rc`), then yours (`~/.tfrc`,
  `~/.wpmurc` and `~/.wpmu/common.rc`, `~/.wpmu/tui.rc`), then `./.tfrc`. There is no `rc.d`. A site that must keep a
  setting uses `/restrict`, which can only be raised. A system file that root does not own, or that anyone can write, is
  not read; `--no-system-rc` skips them.
- **Packages**: the newest version across your folder, the system's and the distribution's wins; on a tie yours wins. All
  versions are listed. A global package is read in place.
- **Your own copies**: `~/.wpmu/lib/<id>/<file>` replaces the same file of the winning package, file by file. A system
  override applies only over a system or distribution package.
- **Program scripts**: the one copy whose version matches the program.

## What the installer does

1. Extracts the program and the scripts (`$bin`, `$lib`), and for a global install writes `/etc/wpmu/common.rc`.
2. Stages the signed library files it carries (or fetches newer ones, checked against the bundled root) and runs
   `wpmu --install-libs [--system] FILES`, which verifies each signature and installs it into the packages folder above.
   If wpmu cannot, a fallback copies the files into `~/.wpmu/libs` or `/usr/local/share/waypointmu/libs`, where wpmu
   offers them at its first start.
3. Writes `$lib/VERSION` and `$lib/install.json` so wpmu knows the scripts belong to it and who owns the files.

The object editor is not a library wpmu works with: it is a package for the desktop client. The installer installs it
for your account into `~/.wpmu/gmcpkg` (the package store wpmu and the client share), with the package tool it carries,
as the client's platform. For a global install it is not installed, because that store is per account: each person
installs `waypointmu/object-editor-client` from the Package Manager in the desktop client.

Config files are kept when you edit them and are left in place on uninstall. Everything else the installer put down is
recorded and removed.

## Windows and macOS

Design only, lsinst installs on Linux. On Windows the default would be per user, with the defaults seeded from Program
Files into `%APPDATA%`.

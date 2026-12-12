# WayPointMU installer package

This directory is the complete input for building the WayPointMU installer:

```
installer.lua      the script: components, libraries, options, theme
brand/             icons used by the wizard
payload/
  client/          the desktop client (bundled copy) and its icons
  wpmu/            the terminal client (bundled copy)
  libs/            signed library seeds, used when the network is not available
  tools/           gmcpkg (static), used by the script to fetch newer libraries
trust/             the public root the libraries are verified against
desktop/           template of a desktop launcher; the download step fills in the absolute path to the installer
```

Build it with `../../test/build.sh`; the result is `../../artifacts/WayPointMU-Setup`.
`../../test/stage-payload.sh` stages the parts that come from other repositories.

## Installing (for users)

The installer is one file. Make it executable once, then run it any way you like.

```sh
chmod +x WayPointMU-Setup
```

| How | What you get |
|---|---|
| Double-click it in your file manager | The graphical wizard. If a library it needs is missing, the text wizard opens in a terminal window instead; if that is not possible either, a dialog explains why. |
| `./WayPointMU-Setup` in a terminal | The full-screen text wizard. |
| `./WayPointMU-Setup --gui` | The graphical wizard, from a terminal. |
| `./WayPointMU-Setup --front plain` | One question per line. |
| `./WayPointMU-Setup --yes` | No questions: install for you with the defaults. |

Your file manager may ask you to allow running programs: in GNOME Files open
*Properties > Permissions* and tick *Allow executing file as program*; in
Dolphin, Thunar, PCManFM and Nemo, confirm *Execute* when asked.

### Unattended

```sh
./WayPointMU-Setup --yes                                   # you only, the recommended components
./WayPointMU-Setup --yes --component tui                   # the terminal client and the libraries it needs
./WayPointMU-Setup --yes --exclude lib-object-editor       # leave one thing out
./WayPointMU-Setup --yes --prefix ~/apps/waypointmu --no-add-path
./WayPointMU-Setup --yes --opt update_libs=false           # use the libraries in this file, no downloads
sudo ./WayPointMU-Setup --yes --scope global               # everyone, under /usr/local
./WayPointMU-Setup --dry-run --json                        # show what would happen
```

Components: `gui` (desktop client), `tui` (terminal client), and the libraries
`lib-tf-lib`, `lib-cairn-tf`, `lib-help`, `lib-object-editor`. Anything a
component needs is installed with it.

### Libraries

The installer contains a signed copy of each library. With a connection it asks
the WayPointMU repository for the newest release (verified against the bundled
root) and uses that instead; without one, or with `--offline`, it uses its own
copy. Either way the library lands in `share/waypointmu/libs`, where both
clients pick it up the first time they start.

### Uninstalling

```sh
./WayPointMU-Setup uninstall --app org.waypointmu --yes             # user install
sudo ./WayPointMU-Setup uninstall --app org.waypointmu --scope global --yes
```

## Where things go

| | User install | Global install |
|---|---|---|
| Programs | `~/.local/bin` | `/usr/local/bin` |
| Libraries | `~/.local/share/waypointmu/libs` | `/usr/local/share/waypointmu/libs` |
| Desktop entry, icons | `~/.local/share/applications`, `~/.local/share/icons` | `/usr/local/share/...` |
| Record (for uninstall) | `~/.local/state/lsinst/records` | `/var/lib/lsinst/records` |

`~/.local/bin` is added to your `PATH` in a marked, reversible block.

## Troubleshooting

* Nothing happens on double-click: run it from a terminal to see why. The reason
  is also written to `~/.cache/lsinst/org.waypointmu.log`.
* "needs a graphical session" next to the desktop client: no display was
  reachable (for example over `ssh` without `-X`).
* A global install from the graphical wizard asks for your password through
  `pkexec`. Without a polkit agent, run the installer with `sudo` instead.

# waypointmu-installer

Builds `WayPointMU-Setup`, the one-file installer for the WayPointMU terminal client (wpmu), the desktop client and
their signed libraries. The installer framework is [lsinst](https://github.com/waypointmu/lsinst); everything
specific to WayPointMU is in `packages/WayPointMU/installer.lua`.

## What it is made of

`versions.env` names each part, and a release of this repository bakes exactly those:

| Part | From |
|---|---|
| the framework: `lsinst` (console) and `lsinst-gui` (the wizard) | a release of `waypointmu/lsinst` |
| `wpmu` and its scripts | a release of `waypointmu/wpmu` |
| the desktop client | a release of `waypointmu/waypointmu-client` |
| `gmcpkg`, the package tool the installer carries | built from the commit named in `versions.env` |
| seed libraries and the trust root | `waypointmu/waypointmu-packages` (each signature is checked against the root) |

## Building

```sh
GH_TOKEN=... scripts/build.sh        # Linux; needs gh and go; the result is dist/WayPointMU-Setup
```

To take newer parts, change `versions.env`, push, and tag:

```sh
git tag v0.3.1-beta.2 && git push origin v0.3.1-beta.2     # CI builds, tests and publishes the installer
```

`test/unattended.sh user` runs a user install of the built file, a second run over it, a partial install and the
uninstall. `packages/WayPointMU/README.md` and `LAYOUT.md` describe what the installer does and where files go.

`waypointmu/lsinst` is private for now, so CI needs the repository secret `LSINST_TOKEN` (a token that can read its
releases). The other parts are public.

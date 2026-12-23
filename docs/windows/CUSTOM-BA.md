# Custom bootstrapper application (design, not implemented)

Why: WixStdBA gives a themed wizard with a fixed set of pages. It cannot show a Visual-Studio-style tree with dependency enforcement as you click, per-component progress, or a list of what the registry offers. A Burn **managed bootstrapper application** (C#, WPF) does all of that on the same bundle, the same MSIs and the same manifest. Nothing here is built yet; this is the plan.

## Shape

- A .NET (net48 or the WiX-supported .NET Framework 4.8 host; WiX 5 also supports `WixToolset.BootstrapperApplicationApi`) WPF application referenced from `Bundle.wxs` with `<BootstrapperApplication SourceFile=...>` instead of `bal:WixStandardBootstrapperApplication`. Same chain, same `manifest-chain.wxi`.
- The BA derives from `BootstrapperApplication` (BootstrapperApplicationApi). Burn events drive it: `DetectBegin/DetectPackageComplete` (what is installed, per package), `PlanPackageBegin` (set `RequestedState` to Present or None from the tree), `ExecuteProgress`/`CacheAcquireProgress` (progress per package), `Error`, `ResolveSource`/`CacheAcquireBegin` (downloads).
- Theme: WPF resources (the same palette tokens as `waypointmu-ui-common` `app.css`: `#14161A`, `#1B1E23`, `#4C8DFF`; Segoe UI), real dark-styled controls.

## Reading the manifest

- The baked manifest is carried in the bundle as a payload (`manifest.json`, already produced by `scripts/windows-manifest.py`) and read at startup with `System.Text.Json`. Schema 1, `docs/windows/REQUIREMENTS.md` section 10.3.
- Tree nodes come from `components[]`: `group` is the parent node (Standard, Core, Widgets), `title`/`version`/`size` the label, `default_on` the initial check, `required` a locked check.
- Online "newer manifest" (decision in section 9): the BA fetches the channel manifest (`channels/beta.json`), verifies it (hash pinned in the bundle, or a signature once a signing key exists), and offers "baked set" or "newest set". Choosing the newest set means the packages in that manifest are added to the plan at run time: Burn cannot add packages that are not in the bundle, so newer library versions are installed by the BA running `msiexec` on the downloaded, hash-verified MSIs itself (it then owns their Add/Remove record) or, simpler, by fetching `.mudcpk` files into `<install>\libs` directly after the chain. This is the one place the custom BA leaves the pure-Burn model and needs its own design review.

## Enforcing `requires`

- Build the graph from `requires` (already closed and cycle-checked by the build; the BA re-checks).
- Checking a node checks everything it needs, recursively. Unchecking a node that a checked node needs is refused: the box stays checked and shows "needed by Waypoint Chat". A `required` node has a locked box.
- Result is a set of component ids; the BA sets the bundle variables `OPT_<id>` accordingly so the existing generated `InstallCondition`s keep working unchanged (the closure is then redundant, a safety net).

## Download with progress

- Burn does the downloading and hash verification (`DownloadUrl` payloads, SHA-512 checked by the engine). The BA shows `CacheAcquireProgress` (bytes per payload) and `ExecuteProgress` (MSI progress) as per-row bars in the tree, with the overall bar from `Progress`.
- Failures: a hash mismatch or a 404 is shown on the row ("checksum does not match the release; nothing was installed"), the rest of the plan is not run (the chain is `Vital`).

## The registry list

- A second tab, "Repository", lists packages of the signed registry that the installer does not carry. The BA reads the registry's `index.json` (hash-pinned through `repo.json`, whose root signature it verifies with the same trust root the client uses, `packages/WayPointMU/trust/gmcp-root-1.json`), shows name, version, description and `requires`, and installs a chosen package by fetching the `.mudcpk` into `<install>\libs` after the chain (the client verifies the package itself when it loads it).
- "New packages ready to install": on later runs (Modify), the BA compares installed library versions (from the library MSIs' registration) with the manifest or registry and flags newer ones.

## Work estimate and risks

- C# project, a test host that fakes the engine (`IEngine`), and the VM run: a few weeks of work; the Burn managed host (`WixToolset.BootstrapperApplicationApi`) and its .NET runtime requirements need a decision (framework-dependent .NET Framework 4.8 is in every Windows 10/11; modern .NET would have to be carried).
- Accessibility: WPF with UI Automation names on every control; the screen-reader mode of the client is a requirement the installer should meet too.

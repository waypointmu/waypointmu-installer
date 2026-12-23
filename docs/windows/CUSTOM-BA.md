# The setup window (custom managed bootstrapper application): built

Source: `packages/windows-wix/ba` (WinForms, net462, `WixToolset.BootstrapperApplicationApi` 5.0.2, out-of-process: `Program.cs` calls
`ManagedBootstrapperApplication.Run`). The bundle (`Bundle.wxs`) starts it with `<BootstrapperApplication SourceFile="WpmuBA.exe">
<bal:WixManagedBootstrapperApplicationHost/>` and ships beside it `mbanative.dll`, `gmcpkg.exe`, `gmcp-root-1.json`, `libs.json`,
`license.rtf` and the two images. Design and behaviour: `docs/windows/REQUIREMENTS.md` section 13.

- `SetupApp.cs`: the Burn events (detect, plan, apply, progress, error) and the whole flow, including the library step and its rollback.
  The same code serves `/quiet`, `/passive` and the full window.
- `Registry.cs`: runs the bundled `gmcpkg.exe` hidden and reads its JSON (`source add`, `search`, `install`, `verify`).
- `MainForm.cs`: the pages (licence, options with the library list and dependency pull-in, progress per library, modify, result).

What is deliberately not done: signing (no certificate yet), localisation, and a test host that fakes the engine.

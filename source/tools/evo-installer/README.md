# Evo Installer for Windows

Run `Evo-Installer.cmd` from the repository root. It builds the Windows Forms
application with the Windows .NET Framework compiler and opens it. Requires
.NET Framework 4.8, Windows PowerShell 5.1 and Windows OpenSSH. No NuGet packages,
SCP service or .NET SDK are required. Visual Studio can open `EvoInstaller.csproj`.

The first view is offline. **Connect / refresh HU** is the only way to read the
car. Select apps with the checkboxes, confirm the parked state, then choose
install/update, remove, or update installed apps. Each operation displays a plan
including missing dependencies. The backend reads the live state again before
applying a confirmed plan and rejects changes if its inputs have changed.

Repository discovery lists native manifests and verifies complete candidate
folders against `SHA256SUMS`. Existing fork-specific build definitions retain
the CDS and HUD variants. Newly packaged menus are discovered from packages;
their local compatible binaries must still be built. External service bundles
such as Wired CarPlay are shown with their requirements, not installed as bare
plugins. System read-only plugins are listed but cannot be replaced or removed.

App manifests generally have no semantic version. The UI shows a declared
version when present, otherwise a SHA-256 package identifier. New installations
record this identity and dependencies in `.evo-app.json` alongside the app.
Older HU installs without it show an unknown version. A matching marker identifies
the package; it is not a continuous integrity check of all live files. Each
installation independently verifies the uploaded and installed bytes.

Dependencies use `source/tools/evo-app-dependencies.json`, schema 1:

```json
{"schema":1,"apps":{"Example":{"requires":[{"name":"Helper","minVersion":"1.0","maxVersion":"2.0"}],"external":[]}}}
```

Version bounds require declared numeric versions (2–4 components); an unknown
version never satisfies a bound. Cycles, missing packages and removal of a
required installed dependency are rejected. There are currently no declared
hard app-to-app dependencies in the upstream native menus; connector/framework
IDs in manifests are not treated as application dependencies. BoostDeck can use
the optional iDrive Appearance palette without requiring that menu to be present.

Install/update reuse the existing verified two-session deployment and receipts.
Removal moves entire writable app folders, including hidden settings, to a new
`CodexAppTests/<run>/removed` backup. Failure rolls back the selected set; a failed
rollback retains the lock and recovery directory. This is separate from the
command-line uninstall operation, which restores a previous deployment.
The GUI never restarts iDrive or resets ECU state automatically. Removing a menu
does not undo controls previously sent from that menu.

Passwords entered in the window go to PowerShell on standard input, never in
process arguments or persisted GUI settings. Blank uses the existing private
SSH configuration. Host key verification is unchanged. No connection is made
at startup or during tests. A running operation must finish before closing the GUI.

Choose the HUD variant explicitly before including HudTest in an update.
Until selected it is skipped with a notice, so update-all cannot silently
replace a previously installed UpstreamCds variant with Legacy. Variant folders
have their own verified `SHA256SUMS` and must be built separately when absent.

Offline verification:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File source/tools/test_evo_gui.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File source/tools/evo-installer/build.ps1 -Test
```

Run `source/native/tests/test_gui_remove.py` in the host-test container after
generating its fixtures. It checks full-folder preservation, symlink rejection,
manifest race checks and rollback after the second move fails. Live installation,
removal and appearance effects require a separate parked vehicle test.

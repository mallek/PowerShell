# PowerShell

PowerShell **7+** profile, modules, and scripts. The successor to
[mallek/WindowsPowerShell](https://github.com/mallek/WindowsPowerShell) after the
Windows PowerShell 5 → 7 migration.

This repo is the full contents of `Documents\PowerShell` — clone it there and go.

## Install

```powershell
git clone git@github.com:mallek/PowerShell.git $HOME\Documents\PowerShell
pwsh -NoProfile -File $HOME\Documents\PowerShell\Setup.ps1 -Role desktop
```

Roles are `desktop`, `work` and `cabinet`. Open a new PowerShell 7 session and the
profile loads automatically.

### Moving a checkout from before the catalog

Do not `git pull` it. A DLL in use stops git from clearing the old folders, and git still
reports success. This script handles that, tags the old commit `pre-catalog`, and runs Setup:

```powershell
cd (Split-Path $PROFILE)
git fetch
git show origin/master:Move-ToCatalog.ps1 | Set-Content $env:TEMP\Move-ToCatalog.ps1
pwsh -NoProfile -File $env:TEMP\Move-ToCatalog.ps1 -Role work
```

To go back, or to check out any older commit, remove the links first. Git cannot replace
them itself and leaves the checkout half moved:

```powershell
pwsh -NoProfile -File .\Setup.ps1 -Unlink
git reset --hard pre-catalog
```

## Prerequisites

These are referenced by the profile; install whatever you use:

- **PowerShell 7+** (`winget install Microsoft.PowerShell`)
- **fnm** — Fast Node Manager, for `node` version switching (`winget install Schniz.fnm`)
- **fzf** — fuzzy finder, powers the bundled PSFzf bindings (`winget install junegunn.fzf`)
- **git** — for posh-git status and the git aliases in `Scripts/Posh-Git-Alias.ps1`

## Layout

| Path | What |
|------|------|
| `Microsoft.PowerShell_profile.ps1` | The profile — path, modules, prompt, aliases, Docker/Tapestry WSL forwarding |
| `Available/` | Every module, vendored at known-good versions. Having one here does not turn it on |
| `Modules/` | Not tracked. Links to the modules this machine has enabled |
| `modules.json` | Which roles get each module by default, and whether it loads at startup or on demand |
| `Core/` | The module manager and per-machine config reader |
| `Setup.ps1` | Gives a machine its role |
| `Scripts/` | Dot-sourced at startup: Banner (system info), Get-DiskFree, Get-Hosts, git aliases, `sudo`/`touch` helpers |
| `Logos/` | ASCII art used by `Banner.ps1` |

## Modules

```powershell
Get-ProfileModule              # what is on here, and why
Enable-ProfileModule PSColor   # on for this machine, whatever its role says
Disable-ProfileModule Pester   # off for this machine
Set-ProfileMachine work        # change the role
```

A disabled module is not in `Modules/` at all, so PowerShell cannot autoload it. A shell
that already loaded it keeps it until it closes.

To add a module, put it in `Available/<Name>/` and give it an entry in `modules.json`.

### Command Palette commands

A module that ships a `palette.json` gets commands in PowerToys Command Palette, through the
Workbench extension (`mallek/command-palette`). Enabling the module adds them and disabling it
removes them. Nothing needs a build.

```json
{ "commands": [
  { "id": "rocky.open", "title": "Rocky: Open", "icon": "E756", "run": "Start-RockySession" },
  { "id": "rocky.spawn.list", "title": "Rocky: Spawn", "icon": "E768", "list": "Get-AgentKickoffPalette" }
] }
```

Never change an `id` once it is in use: hotkeys and aliases are bound to it. `icon` is a
Segoe Fluent Icons code. Optional: `subtitle`, and `toast` for what `run` says when it worked.
Each command has one of:

- `run`: a PowerShell line. It runs with no profile, and a failure shows its error message.
- `list`: a command that writes one JSON object, shown as a page.
- `native`: the name of a command built into Workbench (`window.rescue`, `window.pull`).

A list looks like this. Only an item's `title` is required. `watch` names files or folders that
refresh the list when they change, and each `more` entry has either `run` or `copy`.

```json
{ "subtitle": "now: music",
  "watch": ["C:\\path\\config.txt"],
  "items": [ { "title": "music", "subtitle": "", "section": "", "icon": "EC4F",
    "tags": [ { "text": "current", "color": "#E08A2E" } ], "details": "markdown",
    "run": "Set-AudioMode music", "toast": "Audio: MUSIC",
    "more": [ { "title": "Copy name", "copy": "music" } ] } ] }
```

### Per-machine config

`~\.config\powershell\machine.json` is in no repo. The commands above write the first
three keys. `settings` holds what differs between machines, and anything that names an
employer or an account. This repo is public, so those stay out of the modules:

```json
{
  "role": "desktop",
  "enable": ["PSColor"],
  "disable": [],
  "settings": {
    "Spawn": { "assistantRoot": "C:\\Users\\me\\assistant", "trustedRoots": ["D:\\code"] },
    "Dispatch": { "root": "C:\\Users\\me\\marvin\\state\\dispatcher" },
    "NightlyClose": { "gitHubOwner": "some-org", "jiraSite": "https://example.atlassian.net", "jiraProject": "ABC" }
  }
}
```

`assistantRoot` defaults to `~\rocky`, `trustedRoots` to that plus `D:\Skunkworks`, and
Dispatch's `root` to `~\marvin\state\dispatcher`. Setting `trustedRoots` replaces the
whole list. NightlyClose has no defaults: without `gitHubOwner` it does not read pull
requests, and without `jiraSite` (or `ATLASSIAN_SITE` in the assistant's `.env`) it does
not read Jira. Setting names are case sensitive.

`Spawn.preferPsmux` (`true` or `false`, off by default) is for a machine where MARVIN runs
in psmux. With it on, a session started from outside psmux, such as from the Command Palette
or a plain tab, opens as a window of that psmux session while it is running, and as a
Windows Terminal tab when it is not.

`Zones.monitor` is FancyZones' name for the monitor Zones: Layout switches. Until it is set,
that page lists the names to choose from.

There is no setting that turns permission checks off. Spawn launches every session with
`--permission-mode` (auto by default) on every machine.

Anything else for one machine goes in `profile.local.ps1` beside that file. The profile
runs it last.

### Tests

```powershell
pwsh -NoProfile -Command "Import-Module .\Available\Pester; Invoke-Pester Core, Available\Spawn, Available\OpEnv, Available\DeepClaude, Available\Dispatch, Available\Marvin, Available\NightlyClose, Available\Rocky, Available\Sessions, Available\AudioMode, Available\Zones"
```

## Notes

- Modules are **vendored deliberately** (not installed from the gallery) so this is a
  reproducible snapshot — the exact thing that would have prevented a painful migration
  where modules went missing.
- `Banner.ps1` and the prompt degrade gracefully (no errors) in non-interactive,
  redirected, or headless hosts.
- The profile **warns** if an enabled module is missing or fails to load instead of
  silently swallowing it.

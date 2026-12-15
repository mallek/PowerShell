@{
    RootModule = 'Marvin.psm1'
    ModuleVersion = '1.7.0'
    RequiredModules = @(@{ModuleName='Spawn'; ModuleVersion='1.10.0'})
    GUID = 'b4e2f8a1-3c7d-4a9e-8f1b-6d5c2e9a7b4f'
    Author = 'Travis Haley'
    CompanyName = 'Personal'
    Copyright = '(c) 2026 Travis Haley. All rights reserved.'
    Description = 'MARVIN - Manages Appointments, Reads Various Important Notifications. AI Chief of Staff powered by Claude Code.'
    PowerShellVersion = '7.0'
    FunctionsToExport = @('marvin', 'mcode', 'Show-MarvinBanner', 'Start-Dispatcher', 'Start-MarvinSession', 'Stop-MarvinSession', 'Show-MarvinWindow', 'Get-MarvinWindowPalette')
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @('mstart', 'mdispatch', 'mstop')
    PrivateData = @{
        PSData = @{
            Tags = @('AI', 'Claude', 'Productivity', 'Assistant', 'MARVIN')
            ReleaseNotes = @'
Version 1.7.0
- palette.json: Marvin: Windows lists the windows of the marvin psmux session (Get-MarvinWindowPalette). Enter runs Show-MarvinWindow.
- Show-MarvinWindow -Name <window>: the palette's prefix + w. Selects that window in the session and brings the attached Windows Terminal tab (found by its MARVIN title) to the front. It opens an attached tab only when no terminal is attached. psmux has one view per session, so a second attached tab always mirrors the first; -NewTab opens one anyway. -DryRun returns the commands.

- Start-MarvinSession -Psmux (Marvin: Open, mstart -Psmux) brings the attached tab to the front when the session already has one, and no longer opens a second tab that mirrors it. With no tab attached, or if the tab cannot be found, it opens one as before. The NODISPATCH marker is left alone when nothing is launched.

Version 1.6.0
- palette.json: Marvin: Open (mstart -Psmux) and Marvin: Spawn in the Command Palette.
- Requires Spawn 1.10.0.

Version 1.5.1
- Start-Dispatcher no longer passes -SkipPermissions. The dispatcher launches in auto permission mode (Spawn 1.8.0's default) with the same draft-only settings file.
- Requires Spawn 1.8.0.

Version 1.5.0
- Start-Dispatcher opens the dispatcher as the right-hand 40% pane of window 0 (Spawn's -Pane -PaneTarget marvin), titled 'dispatch'; split-window -d keeps focus on MARVIN's pane. -Window opts back into the separate 'dispatch' window.
- Start-MarvinSession -Psmux titles window 0's own pane 'marvin' and, after Start-Dispatcher, sets pane-border-status top and pane-border-format ' #{pane_title} ' on window 0 so the borders label both panes. Window 0 prints 'dispatch pane started'.
- Stop-MarvinSession (alias mstop): psmux -L marvin kill-session -t marvin, never kill-server. Without -Force it refuses while any pane runs node/claude outside the panes titled 'marvin'/'dispatch' and the window named 'dispatch', listing the offending panes. -DryRun returns the command.
- Requires Spawn 1.6.0 (pane mode, Get-AgentPane).

Version 1.4.1
- Start-Dispatcher launches with the draft-only profile dispatch\settings-draft.json (no Jira comment or edit) instead of settings.json; the dispatcher reads untrusted Slack text and never writes to Jira. Spawns keep their per-kind profiles. Window 0 prints 'dispatch window started' on success and, on failure, appends a "dispatcher launch failed" line to state\dispatcher\log.md. Start-MarvinSession -Psmux -NoDispatch writes state\dispatcher\NODISPATCH (a default -Psmux launch removes it) so /dispatch list does not nag about a deliberate opt-out.

Version 1.4.0
- Start-Dispatcher (alias mdispatch): opens the dispatch watcher as a window named 'dispatch' in the marvin psmux session, via Spawn's Start-AgentSession with -Backend psmux, -SkipPermissions and -Settings dispatch\settings.json, seeded from dispatch\kickoff.md. Defaults to sonnet at medium effort.
- Start-MarvinSession -Psmux now starts the dispatcher before launching MARVIN in window 0 (a failure only warns). Because new-session -A ignores the command on re-attach, it starts only when the session is created. Skip it with the new -NoDispatch switch. The plain (non-psmux) path is unchanged.
- Requires the Spawn module (1.5.0, for -Settings).

Version 1.3.0
- Start-MarvinSession -Psmux: runs MARVIN as window 0 of the psmux session 'marvin' in namespace 'marvin', inside the agent-relay tab. Spawn 1.4.0 detects that session and opens spawned work as sibling psmux windows, where agent teams get split panes and everything survives the terminal closing. new-session -A re-attaches when the session already exists. Opt-in; plain mstart is unchanged.
- The psmux path loads the profile in quick mode (PWSH_PROFILE_QUICK=1, no banner) in MARVIN's pane, and the hosting tab runs pwsh with no profile at all.

Version 1.2.0
- Start-MarvinSession now names the session for Remote Control (--remote-control, default 'MARVIN'), passed through `marvin`'s existing @args forwarding so that function needed no changes. Spawn names every session it launches, so without this the MARVIN session was the one tab in the group that was not findable or steerable from the app. Override with -Name, or opt out with -NoRemoteControl to match Spawn's switch of the same name. The name is sanitized the same way Spawn sanitizes its own.

Version 1.1.0
- Start-MarvinSession (alias mstart): opens MARVIN in the shared 'agent-relay' Windows Terminal window, creating that window if it does not exist. This is the entry point the keyboard macro and any desktop shortcut should call. The Spawn module defaults to the same window name, so `spawn` now opens its agent tabs as siblings of the MARVIN session instead of in a separate window.
- The window name lives in the module rather than in the macro, so it travels with the repo to every machine and the macro never needs editing again. Keep $script:MarvinWindow and the Spawn module's default -Window in sync.
- Start-MarvinSession clears inherited NO_COLOR and CLAUDE_CODE_CHILD_SESSION and sets CLAUDE_CODE_FORCE_SESSION_PERSISTENCE, matching Spawn 1.3.0. Launching MARVIN from inside an agent tool call previously produced a monochrome session with no recoverable transcript.
- `marvin` is unchanged and still runs in the current shell and window, forwarding all arguments to claude.
- PowerShellVersion raised to 7.0 to match the rest of the repo and the pwsh-only launch path.

Version 1.0.0
- Initial module release
- marvin command to launch MARVIN via Claude Code
- mcode command to open MARVIN in IDE
- ASCII banner on launch
'@
        }
    }
}

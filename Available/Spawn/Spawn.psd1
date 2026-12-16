@{
    RootModule = 'Spawn.psm1'
    ModuleVersion = '1.13.0'
    GUID = 'a7f3c9d2-5e81-4b6a-9c4d-2f8e1a3b7d60'
    Author = 'Travis Haley'
    CompanyName = 'Personal'
    Copyright = '(c) 2026 Travis Haley. All rights reserved.'
    Description = 'Spawn - launches a fresh agent CLI session in a new psmux window or Windows Terminal tab, pointed at a self-contained handoff/kickoff file.'
    PowerShellVersion = '7.0'
    FunctionsToExport = @('Start-AgentSession', 'Get-AgentKickoff', 'Get-AgentKickoffPalette', 'Get-AgentWindow', 'Get-AgentPane', 'Close-AgentWindow', 'Test-AgentWorkDirTrust', 'Get-AgentPaneText')
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @('spawn')
    PrivateData = @{
        PSData = @{
            Tags = @('AI', 'Claude', 'Productivity', 'Spawn', 'Handoff', 'psmux')
            ReleaseNotes = @'
Version 1.13.0
- Sessions are launched with --name set to the title, so a session and its tab have the same name.

Version 1.12.0
- Windows Terminal tabs keep the name they were opened with. Claude Code used to rename them as it worked.

Version 1.11.0
- Machine setting preferPsmux (off by default). With it on, -Backend auto picks psmux whenever MARVIN's session is running, also for a launch from outside psmux: the Command Palette, or spawn typed in a plain tab. When the session is not running it opens a Windows Terminal tab as before. -Backend psmux and -Backend wt are unchanged.
- The palette list's Window line says where the session will open when preferPsmux is on.

Version 1.10.0
- Get-AgentKickoffPalette: every kickoff and handoff as a Command Palette list. The Rocky and Marvin modules' palette.json files use it.
- Kickoff and settings paths are quoted properly: a file name with an apostrophe used to open a tab with a parse error, and one with a ; could run code.

Version 1.9.0
- One Spawn again, second time: the desktop and work lines both shipped a 1.8.0 and are merged here. The same behavior on every machine.
- No launch can turn permission checks off. Every session gets --permission-mode (auto by default), whether it is started by a parameter or by a kickoff header. The headerSkipPermissions machine setting is gone and is ignored if still present; Get-AgentKickoff no longer returns SkipPermissions (use Attended).
- -SkipPermissions stays deprecated and ignored, with a warning, so existing callers keep working.

Version 1.8.0 (work)
- Sessions launch with --permission-mode auto. -PermissionMode auto|acceptEdits|manual|dontAsk|plan overrides it; bypassPermissions is not accepted, so this launcher can no longer start a session with permission checks off.
- -SkipPermissions is deprecated and ignored. It no longer adds --dangerously-skip-permissions; it is still accepted, with a warning, so existing callers (the spawn, handoff and dispatch skills, Marvin's Start-Dispatcher) keep working and get auto mode.

Version 1.8.0 (desktop)
- One Spawn again: the desktop and work lines both grew a 1.4.0 and are merged here. The kickoff header drives every launch, on both the psmux and wt backends.
- Start-AgentSession refuses a work dir Claude Code does not trust yet, on every machine.
- Per-machine settings in machine.json: assistantRoot and trustedRoots. (headerSkipPermissions, which let a kickoff header add --dangerously-skip-permissions, was removed in 1.9.0.)

Version 1.6.0
- Pane mode: -Pane [-PaneTarget marvin] (psmux backend only; throws '-Pane requires -Backend psmux' otherwise, including when auto resolves to wt). Runs split-window -h -d -l 40% -P -F '#{pane_id}' -t <session>:<PaneTarget> instead of new-window, titles the new pane with select-pane -t <id> -T <name>, then re-selects the previously active pane because select-pane -T moves focus. Refuses when the target window already has a pane with that title. -DryRun shows the split-window command followed by '; psmux ... select-pane -t <new-pane-id> -T <name>'. '.{last}' is not used: in psmux 3.3.8 it resolves to the original pane, not the new one.
- Get-AgentPane [-Window marvin]: lists a window's panes as Id, Title, Command, Active.

Version 1.5.0
- Settings parameter: -Settings <path> validates the file exists and passes it through as --settings '<resolved path>', so unattended pipeline sessions can carry a deny-listed settings file.

Version 1.4.0 (work)
- psmux backend: -Backend auto|psmux|wt. auto picks psmux when this process runs inside psmux AND MARVIN's namespaced session (-L marvin, session marvin) exists, else wt. The window is created with an explicit argv (new-window -- pwsh ...), so nothing is typed into a pane and no Enter/C-m ambiguity exists. Refuses to launch when the session is missing or a window with the same name already exists.
- -Team: runs the session as an agent-team lead (CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1; --teammate-mode tmux on psmux, in-process on wt, passed explicitly because a window started with a command skips psmux's claude wrapper). Without -Team, agent teams are set to 0, so every subagent - including ones Claude names on its own - stays in-process and invisible even though psmux turns teams on in every pane.
- Quick profile: pwsh starts with -NoProfile, then the launch sets PWSH_PROFILE_QUICK=1 and dot-sources $PROFILE, which skips the startup banner and PSFzf. Applies to both backends; an env var alone cannot reach a wt tab.
- Get-AgentWindow lists the psmux session's windows (name, dead flag, foreground command, pane count). Close-AgentWindow kills exactly one named window and refuses MARVIN's own; nothing in this module ever calls kill-server.

Version 1.4.0 (desktop)
- The launch policy moved into the module. Start-AgentSession needs only the kickoff file: model, effort, work dir, window, and skip-permissions default to what its header implies, and any explicit parameter overrides that for one launch. Skills and the Command Palette Rocky extension no longer carry their own copy of the rules.
- Get-AgentKickoff: parse a kickoff or handoff header into the launch it implies. With no -Path it lists every kickoff in rocky state\spawns and state\handoffs.
- HandoffFile is positional: spawn <file>.

Version 1.3.0
- Effort parameter: --effort low/medium/high/xhigh, independent of Model (Model sets the capability ceiling, Effort sets how much reasoning is spent under it). 'max' is rejected at launch time on purpose - it is an in-session escalation made by someone watching the work, not a level chosen blind.
- Clear inherited NO_COLOR and force truecolor (FORCE_COLOR=3, COLORTERM=truecolor). Spawning from inside an agent tool call leaked NO_COLOR=1 into the new tab, rendering the spawned CLI monochrome.
- The child command is now passed as -EncodedCommand (Base64/UTF-16LE). wt.exe treats ';' as its own command separator even inside a quoted argument after '--', so a multi-statement command string was being shredded into extra tabs.
- Transcript persistence moved into the child command, which the -EncodedCommand change makes safe. CLAUDE_CODE_CHILD_SESSION is now cleared as well as CLAUDE_CODE_FORCE_SESSION_PERSISTENCE being set, and neither one mutates the launching shell's environment any more (1.2.1 had to set it on this process because of the semicolon constraint that no longer applies).

Version 1.2.1
- Force transcript persistence on spawned sessions. wt.exe inherited CLAUDE_CODE_CHILD_SESSION from the launching Claude Code process, so the new session disabled its own transcript and could never be recovered with /resume. CLAUDE_CODE_FORCE_SESSION_PERSISTENCE is now set on this process before the launch so the whole tree inherits it.

Version 1.2.0
- Remote Control is now ON by default (findable/steerable from the app - the right default for phone/away work). Opt out with -NoRemoteControl for a truly fire-and-forget sweep or an account without Remote Control. Replaces the old opt-in -RemoteControl switch.

Version 1.1.0
- RemoteControl switch: --remote-control named after the tab title (always named, or the flag would swallow the positional prompt)

Version 1.0.1
- Neutral default window name (agent-relay)

Version 1.0.0
- Start-AgentSession: open a new Windows Terminal tab running the agent CLI
- spawn alias
- DryRun mode for confirm-first launches
'@
        }
    }
}

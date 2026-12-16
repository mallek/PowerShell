#
# Spawn PowerShell Module
# Launches a fresh agent CLI session pointed at a self-contained handoff/kickoff
# file, either in a new Windows Terminal tab or in a new window of MARVIN's psmux
# session.
#

. "$PSScriptRoot\..\..\Core\MachineConfig.ps1"

# The launch policy lives here and nowhere else. Skills, the Command Palette
# extension, and the shell all hand Start-AgentSession a kickoff file and let
# its header decide model, effort, work dir, and window. Permissions are not the
# header's to decide: every session launches in a permission mode, auto by default,
# and nothing here can start one with permission checks off.
$script:AssistantRoot = Get-MachineSetting -Module Spawn -Name assistantRoot -Default (Join-Path $HOME 'rocky')
$script:TrustedRoots = @(Get-MachineSetting -Module Spawn -Name trustedRoots -Default @($script:AssistantRoot, 'D:\Skunkworks'))
# A machine where MARVIN lives in psmux turns this on, so a spawn started outside psmux
# (the Command Palette, a plain tab) still opens as a window of that session.
$script:PreferPsmux = (Get-MachineSetting -Module Spawn -Name preferPsmux -Default $false) -eq $true
$script:AutoSpawnPhases = @('brainstorm', 'plan', 'implement')
$script:HighEffortPhases = @('brainstorm', 'plan')

function Test-TrustedWorkDir {
    param([string]$Path)

    if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Container)) {
        return $false
    }

    $full = [System.IO.Path]::GetFullPath($Path).TrimEnd('\')
    foreach ($root in $script:TrustedRoots) {
        $rootFull = [System.IO.Path]::GetFullPath($root).TrimEnd('\')
        if ($full -ieq $rootFull -or $full.StartsWith($rootFull + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }

    return $false
}

function Get-KickoffHeader {
    param([string[]]$Lines, [string]$Name)

    foreach ($line in $Lines) {
        if ($line -match '^\s*(?:-\s*)?\*\*([A-Za-z ]+):\*\*\s*(.*)$' -and $Matches[1] -ieq $Name) {
            return $Matches[2]
        }
    }

    return $null
}

function Get-AgentKickoff {
    <#
    .SYNOPSIS
        Read a kickoff or handoff file and return the launch its header implies.
    .DESCRIPTION
        Headers are hand-written and loose ("**Target model:** Fable/Opus, fresh",
        "**Effort:** CLI default", "**Workspace:** D:\Skunkworks\x (main is at ...)"),
        so parsing is lenient: the first model or effort word named wins.

        Kind comes from the folder: a file under a 'handoffs' directory is a
        pipeline relay, anything else is an ad-hoc spawn.

        Handoffs: WorkDir is rocky, Window is the slug, unattended only for the
        forward authoring phases (brainstorm, plan, implement), effort high for
        brainstorm and plan unless the header says otherwise.

        Spawns: attended unless Mode starts with 'unattended'. Attended spawns run
        from rocky for its curated permissions. Unattended ones run from the
        kickoff's Workspace when it is trusted (rocky or under D:\Skunkworks), else
        from rocky. Window is agent-relay.

        Attended or not, the session launches in a permission mode (auto by
        default). A header cannot turn permission checks off.

        With no -Path, lists every kickoff in rocky state\spawns and state\handoffs.
    .PARAMETER Path
        Kickoff .md file(s). Accepts pipeline input from Get-ChildItem.
    #>
    [CmdletBinding()]
    param(
        [Parameter(ValueFromPipeline, ValueFromPipelineByPropertyName)][Alias('FullName')][string[]]$Path
    )

    begin {
        $listAll = -not $PSBoundParameters.ContainsKey('Path') -and -not $MyInvocation.ExpectingInput
    }

    process {
        $files = $Path
        if ($listAll) {
            $files = @('spawns', 'handoffs') |
                ForEach-Object { Join-Path $script:AssistantRoot "state\$_" } |
                Where-Object { Test-Path -LiteralPath $_ -PathType Container } |
                ForEach-Object { Get-ChildItem -LiteralPath $_ -Filter *.md -File } |
                ForEach-Object FullName
        }

        foreach ($file in $files) {
            if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
                Write-Error "Kickoff not found: $file"
                continue
            }

            $resolved = (Resolve-Path -LiteralPath $file).Path
            $lines = @(Get-Content -LiteralPath $resolved -TotalCount 40)
            $slug = [System.IO.Path]::GetFileNameWithoutExtension($resolved)
            $parent = Split-Path -Leaf (Split-Path -Parent $resolved)
            $kind = if ($parent -ieq 'handoffs') { 'Handoff' } else { 'Spawn' }

            $title = $slug
            $heading = $lines | Where-Object { $_.StartsWith('# ') } | Select-Object -First 1
            if ($heading -and $heading -match '^#\s*(?:Spawn:|Handoff:)?\s*(.+)$') {
                $title = $Matches[1].Trim()
            }

            $model = 'opus'
            $modelText = Get-KickoffHeader -Lines $lines -Name 'Target model'
            if ($modelText -and $modelText -match '\b(fable|opus|sonnet|haiku)\b') {
                $model = $Matches[1].ToLowerInvariant()
            }

            $effort = $null
            $effortText = Get-KickoffHeader -Lines $lines -Name 'Effort'
            if ($effortText -and $effortText -match '\b(low|medium|high|xhigh)\b') {
                $effort = $Matches[1].ToLowerInvariant()
            }

            $phase = $null
            $workDir = $script:AssistantRoot
            $window = 'agent-relay'
            if ($kind -eq 'Handoff') {
                $index = $slug.LastIndexOf('--')
                if ($index -ge 0) {
                    $phase = $slug.Substring($index + 2).ToLowerInvariant()
                }

                $attended = -not ($phase -and $script:AutoSpawnPhases -contains $phase)
                $window = $slug
                if (-not $effort -and $phase -and $script:HighEffortPhases -contains $phase) {
                    $effort = 'high'
                }
            } else {
                $modeText = Get-KickoffHeader -Lines $lines -Name 'Mode'
                $attended = -not ($modeText -and $modeText.TrimStart() -match '^unattended')

                $workspaceText = Get-KickoffHeader -Lines $lines -Name 'Workspace'
                if (-not $attended -and $workspaceText -and $workspaceText.Trim() -match '^[A-Za-z]:\\[^\s(]+') {
                    $workspace = $Matches[0].TrimEnd('.', ',', ';', ')')
                    if (Test-TrustedWorkDir -Path $workspace) {
                        $workDir = $workspace
                    }
                }
            }

            [pscustomobject]@{
                Path = $resolved
                Slug = $slug
                Kind = $kind
                Title = $title
                Model = $model
                Effort = $effort
                Attended = $attended
                WorkDir = $workDir
                Window = $window
                Phase = $phase
            }
        }
    }
}

function ConvertTo-QuotedLiteral {
    # A single-quoted PowerShell literal. Not just ': PowerShell also accepts curly
    # quotes as string delimiters, and a file name can contain one.
    param([string]$Text)
    return "'" + [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($Text) + "'"
}

function Format-KickoffAge {
    param([datetime]$Modified)

    $age = (Get-Date) - $Modified
    if ($age.TotalHours -lt 1) {
        return "$([Math]::Max(0, [int][Math]::Floor($age.TotalMinutes)))m ago"
    }
    if ($age.TotalDays -lt 1) {
        return "$([int][Math]::Floor($age.TotalHours))h ago"
    }
    if ($age.TotalDays -lt 14) {
        return "$([int][Math]::Floor($age.TotalDays))d ago"
    }
    return $Modified.ToString('yyyy-MM-dd', [cultureinfo]::InvariantCulture)
}

function Get-AgentKickoffPalette {
    <#
    .SYNOPSIS
        Every kickoff and handoff as a Command Palette list (JSON).
    .DESCRIPTION
        The list command behind Rocky: Spawn and Marvin: Spawn. README, "Command Palette
        commands", has the shape. Enter on an item runs Start-AgentSession with only the
        file, so the launch policy stays in this module.
    #>
    [CmdletBinding()]
    param()

    $folders = @('handoffs', 'spawns' | ForEach-Object { Join-Path $script:AssistantRoot "state\$_" })
    $kickoffs = @(Get-AgentKickoff | ForEach-Object {
            $_ | Add-Member -PassThru -NotePropertyName Modified -NotePropertyValue ([System.IO.File]::GetLastWriteTime($_.Path))
        } | Sort-Object @{ Expression = { $_.Kind -ne 'Handoff' } }, @{ Expression = 'Modified'; Descending = $true })

    $items = @(foreach ($kickoff in $kickoffs) {
            $handoff = $kickoff.Kind -eq 'Handoff'
            $path = ConvertTo-QuotedLiteral $kickoff.Path
            $run = "Start-AgentSession -HandoffFile $path"
            $tags = @(@{ text = $kickoff.Model })
            if ($kickoff.Effort) {
                $tags += @{ text = $kickoff.Effort }
            }
            if (-not $kickoff.Attended) {
                $tags += @{ text = 'unattended'; color = '#E08A2E' }
            }

            $details = @(
                "- **Model:** $($kickoff.Model)"
                "- **Effort:** $(if ($kickoff.Effort) { $kickoff.Effort } else { 'CLI default' })"
                "- **Mode:** $(if ($kickoff.Attended) { 'attended' } else { 'unattended (auto mode)' })"
                "- **WorkDir:** ``$($kickoff.WorkDir)``"
                "- **Window:** $(if ($script:PreferPsmux) { "psmux session $script:PsmuxSession while it runs, else $($kickoff.Window)" } else { $kickoff.Window })"
                if ($kickoff.Phase) {
                    "- **Phase:** $($kickoff.Phase)"
                }
                "- **File:** ``$($kickoff.Path)``"
                ''
                'Enter runs the line below. The Spawn module reads the header and applies the launch policy, so the values above are its answer.'
                ''
                '```'
                $run
                '```'
            )
            @{
                title = $kickoff.Title
                subtitle = "$($kickoff.Slug), $(Format-KickoffAge $kickoff.Modified)"
                section = if ($handoff) { 'Handoffs' } else { 'Spawns' }
                icon = if ($handoff) { 'E8AB' } else { 'E768' }
                tags = $tags
                details = $details -join "`n"
                run = $run
                toast = "Spawned $($kickoff.Slug) ($($kickoff.Model))"
                more = @(
                    # Start-Process, so the editor does not hold on to our output pipe.
                    @{ title = 'Open in VS Code'; icon = 'E70F'; run = "Start-Process code -WindowStyle Hidden -ArgumentList $(ConvertTo-QuotedLiteral ('"' + $kickoff.Path + '"'))" }
                    @{ title = 'Copy path'; copy = $kickoff.Path }
                    @{ title = 'Copy launch command'; copy = $run }
                )
            }
        })
    if (-not $items) {
        $items = @(@{ title = 'No kickoff or handoff files'; subtitle = Join-Path $script:AssistantRoot 'state' })
    }

    $handoffCount = @($kickoffs | Where-Object Kind -eq 'Handoff').Count
    @{
        subtitle = "$($kickoffs.Count - $handoffCount) spawns, $handoffCount handoffs"
        watch = @($folders | Where-Object { Test-Path -LiteralPath $_ -PathType Container })
        items = $items
    } | ConvertTo-Json -Depth 6 -Compress
}

# psmux namespace and session that MARVIN and its spawned windows share. Must match
# the Marvin module's Start-MarvinSession -Psmux, or spawns land in a server nobody
# is attached to.
$script:PsmuxNamespace = 'marvin'
$script:PsmuxSession = 'marvin'

function Test-PsmuxSession {
    param(
        [Parameter(Mandatory)][string]$Namespace,
        [Parameter(Mandatory)][string]$Session
    )

    if (-not (Get-Command psmux -ErrorAction SilentlyContinue)) {
        return $false
    }
    & psmux -L $Namespace has-session -t $Session 2>$null
    return ($LASTEXITCODE -eq 0)
}

function Get-PsmuxWindowList {
    param(
        [Parameter(Mandatory)][string]$Namespace,
        [Parameter(Mandatory)][string]$Session
    )

    $format = '#{window_id}|#{window_index}|#{window_name}|#{pane_dead}|#{pane_current_command}|#{window_panes}'
    $lines = & psmux -L $Namespace list-windows -t $Session -F $format 2>$null
    if ($LASTEXITCODE -ne 0) {
        return @()
    }
    return @($lines | Where-Object { $_ } | ForEach-Object {
        $f = $_ -split '\|'
        [pscustomobject]@{
            Id      = $f[0]
            Index   = [int]$f[1]
            Name    = $f[2]
            Dead    = ($f[3] -eq '1')
            Command = $f[4]
            Panes   = [int]$f[5]
        }
    })
}

function Get-PsmuxPaneList {
    param(
        [Parameter(Mandatory)][string]$Namespace,
        [Parameter(Mandatory)][string]$Session,
        [Parameter(Mandatory)][string]$Window
    )

    $format = '#{pane_id}|#{pane_title}|#{pane_current_command}|#{pane_active}'
    $lines = & psmux -L $Namespace list-panes -t "${Session}:$Window" -F $format 2>$null
    if ($LASTEXITCODE -ne 0) {
        return @()
    }
    return @($lines | Where-Object { $_ } | ForEach-Object {
        $f = $_ -split '\|'
        [pscustomobject]@{
            Id      = $f[0]
            Title   = $f[1]
            Command = $f[2]
            Active  = ($f[3] -eq '1')
        }
    })
}

function ConvertTo-DisplayCommand {
    param([Parameter(Mandatory)][string]$Exe, [Parameter(Mandatory)][string[]]$Arguments)

    return "$Exe " + (($Arguments | ForEach-Object {
        if ($_ -match '\s') {
            '"' + $_ + '"'
        } else {
            $_
        }
    }) -join ' ')
}

function Start-AgentSession {
    <#
    .SYNOPSIS
        Spawn a fresh Claude Code session in a new psmux window or Windows Terminal tab.
    .DESCRIPTION
        Builds the launch that sets the working directory (so the repo CLAUDE.md
        loads) and runs the agent CLI with an auto-submitting prompt that points the
        new session at its handoff file. The prompt is a fixed string so no free-text
        punctuation can break the launch. Run from PowerShell only.

        Two backends:
        - psmux: a new window in MARVIN's psmux session (namespace/session 'marvin').
          The window survives the terminal closing, and agent teams inside it get
          real split panes.
        - wt: a new tab in the named Windows Terminal window, as before.
        'auto' picks psmux when MARVIN's namespaced session exists AND either this
        process is itself running inside psmux or the machine setting preferPsmux is
        on; otherwise wt. With preferPsmux on, a launch from outside psmux (the Command
        Palette, a plain tab) joins the session while it runs and opens a tab when it
        does not.

        Only HandoffFile is required. Every launch setting defaults to what the
        kickoff's header implies (see Get-AgentKickoff); pass a parameter only to
        override it for this one launch.
    .PARAMETER HandoffFile
        Absolute path to the kickoff .md the new session reads. Must exist.
    .PARAMETER Model
        Target model tier: opus, sonnet, fable, or haiku. Default: the header.
    .PARAMETER WorkDir
        Absolute path to launch in. Must exist. Default: the launch policy.
    .PARAMETER Effort
        Reasoning effort for the session: low, medium, high, or xhigh. Default: the
        header, else the CLI default. Independent of Model - Model sets the capability
        ceiling, Effort sets how much reasoning is spent under it.
        'max' is deliberately NOT accepted here: it is an in-session escalation, made
        by someone watching the work, not a level chosen blind at launch time.
    .PARAMETER Title
        Tab title / psmux window name. Defaults to the handoff file's base name.
    .PARAMETER Window
        Named Windows Terminal window (wt backend). Default: the slug for a handoff, agent-relay
        for a spawn.
    .PARAMETER Backend
        auto (default), psmux, or wt. psmux and wt are exact; only auto reads the
        preferPsmux machine setting.
    .PARAMETER Namespace
        psmux server namespace (psmux backend). Defaults to marvin.
    .PARAMETER Session
        psmux session name (psmux backend). Defaults to marvin.
    .PARAMETER Pane
        psmux backend only: open the session as a right-hand pane (40% wide) split
        from window -PaneTarget instead of as a new window. The split does not take
        focus, and the new pane is titled with the sanitized -Title so pane borders
        and Get-AgentPane can identify it. Refuses when a pane with that title
        already exists in the target window.
    .PARAMETER PaneTarget
        Name of the psmux window to split with -Pane. Defaults to marvin (window 0).
    .PARAMETER Team
        Run the session as an agent-team lead. Turns agent teams on and sets the
        teammate display: tmux split panes on the psmux backend, in-process on wt.
        Without -Team, agent teams are turned OFF for the session, so every subagent
        it starts - including ones Claude names on its own - stays in-process and
        invisible. psmux turns teams on in every pane, which is why the off case has
        to be explicit.
    .PARAMETER PermissionMode
        Permission mode for the session, passed as --permission-mode. Defaults to
        auto. bypassPermissions is deliberately NOT accepted: this launcher never
        starts a session with permission checks off.
    .PARAMETER SkipPermissions
        Deprecated and ignored. It used to add --dangerously-skip-permissions; it is
        still accepted so existing callers keep working, and the session launches in
        -PermissionMode (auto by default) instead.
    .PARAMETER Settings
        Path to a Claude Code settings file, passed through as --settings. Must exist.
    .PARAMETER NoRemoteControl
        Opt out of Remote Control. By default every session launches with
        --remote-control (named after the title) so it is findable and steerable
        from the app.
    .PARAMETER DryRun
        Return the exact command string without launching anything.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, Position = 0)][string]$HandoffFile,
        [ValidateSet('opus', 'sonnet', 'fable', 'haiku')][string]$Model,
        [string]$WorkDir,
        [string]$Title,
        [string]$Window,
        [ValidateSet('auto', 'psmux', 'wt')][string]$Backend = 'auto',
        [string]$Namespace = $script:PsmuxNamespace,
        [string]$Session = $script:PsmuxSession,
        [switch]$Pane,
        [string]$PaneTarget = 'marvin',
        [ValidateSet('low', 'medium', 'high', 'xhigh')][string]$Effort,
        [switch]$Team,
        [string]$Settings,
        [ValidateSet('auto', 'acceptEdits', 'manual', 'dontAsk', 'plan')][string]$PermissionMode = 'auto',
        [switch]$SkipPermissions,
        [switch]$NoRemoteControl,
        [switch]$DryRun
    )

    if (-not (Test-Path -LiteralPath $HandoffFile -PathType Leaf)) {
        throw "HandoffFile not found: $HandoffFile"
    }

    # Header-driven defaults; anything passed explicitly wins.
    $kickoff = Get-AgentKickoff -Path $HandoffFile
    if (-not $PSBoundParameters.ContainsKey('Model')) {
        $Model = $kickoff.Model
    }
    if (-not $PSBoundParameters.ContainsKey('WorkDir')) {
        $WorkDir = $kickoff.WorkDir
    }
    if (-not $PSBoundParameters.ContainsKey('Window')) {
        $Window = $kickoff.Window
    }
    if (-not $PSBoundParameters.ContainsKey('Effort') -and $kickoff.Effort) {
        $Effort = $kickoff.Effort
    }

    if (-not (Test-Path -LiteralPath $WorkDir -PathType Container)) {
        throw "WorkDir not found: $WorkDir"
    }
    if ($Settings -and -not (Test-Path -LiteralPath $Settings -PathType Leaf)) {
        throw "Settings file not found: $Settings"
    }

    $resolvedFile = (Resolve-Path -LiteralPath $HandoffFile).Path
    $resolvedDir = (Resolve-Path -LiteralPath $WorkDir).Path
    if (-not (Test-AgentWorkDirTrust -WorkDir $resolvedDir)) {
        throw "WorkDir not trusted by Claude Code: $resolvedDir. Open claude there once and accept the trust prompt, then retry. An untrusted spawn hangs on that prompt."
    }
    if ($Settings) {
        $resolvedSettings = (Resolve-Path -LiteralPath $Settings).Path
    }

    if (-not $Title) {
        $Title = [System.IO.Path]::GetFileNameWithoutExtension($resolvedFile)
    }
    $safeName = $Title -replace '[^A-Za-z0-9._-]', '-'

    if ($Backend -eq 'auto') {
        if (($env:TMUX -or $script:PreferPsmux) -and (Test-PsmuxSession -Namespace $Namespace -Session $Session)) {
            $Backend = 'psmux'
        } else {
            $Backend = 'wt'
        }
    }
    if ($Pane -and $Backend -ne 'psmux') {
        throw '-Pane requires -Backend psmux'
    }

    $prompt = "Read $resolvedFile and do what it says."

    # Two inherited environment variables have to be corrected on the CLI's own
    # process, and both are set here in the child command rather than on this one.
    #
    # NO_COLOR: when spawn is launched from inside an agent tool call, the tool
    # environment has NO_COLOR=1 set and the new tab/window inherits it, so the
    # spawned CLI renders monochrome. Clear it and force truecolor.
    #
    # CLAUDE_CODE_CHILD_SESSION: inherited the same way, and it makes the new
    # session's claude disable transcript persistence and hide from cross-session
    # peer listings. Under psmux it can also arrive from a warm standby server that
    # was born inside a Claude tool call, so it is cleared on every backend.
    #
    # PWSH_PROFILE_QUICK: pwsh is started with -NoProfile and the profile is then
    # dot-sourced here with quick mode on, so the pane skips the startup banner and
    # other interactive-only extras nobody sees in an agent pane. An environment
    # variable alone would not work: it has to be set before the profile runs, and
    # a wt tab inherits Windows Terminal's environment, not this process's.
    $prep = "`$env:NO_COLOR=`$null; `$env:FORCE_COLOR='3'; `$env:COLORTERM='truecolor'; " +
            "`$env:CLAUDE_CODE_CHILD_SESSION=`$null; `$env:CLAUDE_CODE_FORCE_SESSION_PERSISTENCE='1'; " +
            "`$env:PWSH_PROFILE_QUICK='1'; if (Test-Path -LiteralPath `$PROFILE) { . `$PROFILE }"

    if ($Team) {
        $prep += "; `$env:CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS='1'"
    } else {
        $prep += "; `$env:CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS='0'"
    }

    $claude = "$prep; claude --model $Model"
    if ($Effort) {
        $claude += " --effort $Effort"
    }
    if ($Team) {
        # A window launched with an explicit command skips psmux's claude wrapper
        # function, so the teammate mode is passed directly. On wt there is no
        # multiplexer to split, so teammates run in-process and are reached through
        # the agent panel.
        if ($Backend -eq 'psmux') {
            $claude += ' --teammate-mode tmux'
        } else {
            $claude += ' --teammate-mode in-process'
        }
    }
    if ($SkipPermissions) {
        Write-Warning "-SkipPermissions is deprecated and ignored; the session launches with --permission-mode $PermissionMode."
    }
    $claude += " --permission-mode $PermissionMode"
    if ($Settings) {
        $claude += " --settings $(ConvertTo-QuotedLiteral $resolvedSettings)"
    }
    # The session gets the tab's own title, so Sessions can match the two.
    $claude += " --name $(ConvertTo-QuotedLiteral $Title)"
    if (-not $NoRemoteControl) {
        # The flag's name value is optional and the prompt is positional, so an
        # unnamed --remote-control would swallow the prompt as its name.
        $claude += " --remote-control $safeName"
    }
    $claude += " $(ConvertTo-QuotedLiteral $prompt)"

    # Base64/UTF-16LE so no separator, quote, or space in the command can be
    # reinterpreted by wt.exe's parser or by psmux's argv handling.
    $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($claude))

    if ($Backend -eq 'psmux' -and $Pane) {
        $target = "${Session}:$PaneTarget"
        if (-not $DryRun) {
            if (-not (Test-PsmuxSession -Namespace $Namespace -Session $Session)) {
                throw "psmux session '$Session' not found in namespace '$Namespace'. Start it with: mstart -Psmux"
            }
            $panes = Get-PsmuxPaneList -Namespace $Namespace -Session $Session -Window $PaneTarget
            if ($panes | Where-Object { $_.Title -eq $safeName }) {
                throw "A pane titled '$safeName' already exists in psmux window '$target'. Close it or pass a different -Title."
            }
        }

        $splitHead = @(
            '-L', $Namespace,
            'split-window', '-h', '-d', '-l', '40%',
            '-P', '-F', '#{pane_id}',
            '-t', $target,
            '-c', $resolvedDir,
            '--', 'pwsh.exe', '-NoExit', '-NoProfile'
        )

        if ($DryRun) {
            $split = ConvertTo-DisplayCommand -Exe 'psmux' -Arguments ($splitHead + @('-Command', $claude))
            $title = ConvertTo-DisplayCommand -Exe 'psmux' -Arguments @('-L', $Namespace, 'select-pane', '-t', '<new-pane-id>', '-T', $safeName)
            return "$split; $title"
        }

        $activeBefore = $panes | Where-Object { $_.Active } | Select-Object -First 1
        $newPane = & psmux @($splitHead + @('-EncodedCommand', $encoded))
        if ($LASTEXITCODE -ne 0) {
            throw "psmux split-window failed with exit code $LASTEXITCODE"
        }
        $newPaneId = "$newPane".Trim()
        if (-not $newPaneId) {
            throw "psmux split-window did not report the new pane id; pane in '$target' is untitled."
        }
        & psmux -L $Namespace select-pane -t $newPaneId -T $safeName
        if ($LASTEXITCODE -ne 0) {
            throw "psmux select-pane -T failed with exit code $LASTEXITCODE"
        }
        if ($activeBefore) {
            & psmux -L $Namespace select-pane -t $activeBefore.Id
        }
        return
    }

    if ($Backend -eq 'psmux') {
        if (-not $DryRun) {
            if (-not (Test-PsmuxSession -Namespace $Namespace -Session $Session)) {
                throw "psmux session '$Session' not found in namespace '$Namespace'. Start it with: mstart -Psmux"
            }
            $existing = Get-PsmuxWindowList -Namespace $Namespace -Session $Session |
                Where-Object { $_.Name -eq $safeName }
            if ($existing) {
                throw "A window named '$safeName' already exists in psmux session '$Session'. Close it or pass a different -Title."
            }
        }

        # Two or more tokens after '--' are an argv psmux executes directly, with no
        # intermediate shell, so the encoded payload reaches pwsh byte for byte.
        # -NoExit keeps the window open after claude exits, for review.
        $psArgs = @(
            '-L', $Namespace,
            'new-window', '-d',
            '-t', "${Session}:",
            '-n', $safeName,
            '-c', $resolvedDir,
            '--', 'pwsh.exe', '-NoExit', '-NoProfile', '-EncodedCommand', $encoded
        )
        $displayArgs = @(
            '-L', $Namespace,
            'new-window', '-d',
            '-t', "${Session}:",
            '-n', $safeName,
            '-c', $resolvedDir,
            '--', 'pwsh.exe', '-NoExit', '-NoProfile', '-Command', $claude
        )

        if ($DryRun) {
            return ConvertTo-DisplayCommand -Exe 'psmux' -Arguments $displayArgs
        }

        & psmux @psArgs
        if ($LASTEXITCODE -ne 0) {
            throw "psmux new-window failed with exit code $LASTEXITCODE"
        }
        return
    }

    # --suppressApplicationTitle keeps the tab's name. Claude Code retitles its tab as it
    # works, which makes one session hard to find among many.
    $wtArgs = @(
        '-w', $Window,
        'new-tab',
        '-d', $resolvedDir,
        '--title', $Title, '--suppressApplicationTitle',
        '--', 'pwsh.exe', '-NoExit', '-NoProfile', '-EncodedCommand', $encoded
    )

    # Human-readable rendering for confirm-first display only. Shows the DECODED
    # command the spawned pwsh will run, not the Base64 blob.
    $displayArgs = @(
        '-w', $Window,
        'new-tab',
        '-d', $resolvedDir,
        '--title', $Title, '--suppressApplicationTitle',
        '--', 'pwsh.exe', '-NoExit', '-NoProfile', '-Command', $claude
    )

    if ($DryRun) {
        return ConvertTo-DisplayCommand -Exe 'wt.exe' -Arguments $displayArgs
    }

    & wt.exe @wtArgs
}

function Get-AgentWindow {
    <#
    .SYNOPSIS
        List the windows in MARVIN's psmux session.
    .DESCRIPTION
        Returns one object per window: Id, Index, Name, Dead, Command, Panes.
        Command is the foreground process of the window's active pane: 'claude' or
        'node' while a session runs, 'pwsh' once claude has exited and -NoExit left
        the shell behind. Returns nothing when the session does not exist.
    .PARAMETER Name
        Only return the window with this name.
    #>
    [CmdletBinding()]
    param(
        [string]$Name,
        [string]$Namespace = $script:PsmuxNamespace,
        [string]$Session = $script:PsmuxSession
    )

    if (-not (Test-PsmuxSession -Namespace $Namespace -Session $Session)) {
        return
    }
    $windows = Get-PsmuxWindowList -Namespace $Namespace -Session $Session
    if ($Name) {
        $windows = $windows | Where-Object { $_.Name -eq $Name }
    }
    return $windows
}

function Get-AgentPane {
    <#
    .SYNOPSIS
        List the panes of one window in MARVIN's psmux session.
    .DESCRIPTION
        Returns one object per pane: Id, Title, Command, Active. Title is the pane
        title set by Start-AgentSession -Pane (for example 'dispatch'). Command is
        the pane's foreground process. Returns nothing when the session does not
        exist.
    .PARAMETER Window
        Window name. Defaults to marvin (window 0).
    #>
    [CmdletBinding()]
    param(
        [string]$Window = 'marvin',
        [string]$Namespace = $script:PsmuxNamespace,
        [string]$Session = $script:PsmuxSession
    )

    if (-not (Test-PsmuxSession -Namespace $Namespace -Session $Session)) {
        return
    }
    return Get-PsmuxPaneList -Namespace $Namespace -Session $Session -Window $Window
}

function Close-AgentWindow {
    <#
    .SYNOPSIS
        Close one spawned window in MARVIN's psmux session.
    .DESCRIPTION
        Kills exactly one window, addressed by name. Never kills the server: a bare
        kill-server hits the default namespace and kill-server -a hits every one.
        Refuses to close the window named after the session itself (MARVIN).
    .PARAMETER Name
        Window name, as shown by Get-AgentWindow.
    .PARAMETER DryRun
        Return the command without running it.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Name,
        [string]$Namespace = $script:PsmuxNamespace,
        [string]$Session = $script:PsmuxSession,
        [switch]$DryRun
    )

    if ($Name -eq $Session) {
        throw "Refusing to close '$Name': that is MARVIN's own window."
    }

    $psArgs = @('-L', $Namespace, 'kill-window', '-t', "${Session}:$Name")
    if ($DryRun) {
        return ConvertTo-DisplayCommand -Exe 'psmux' -Arguments $psArgs
    }

    if (-not (Get-AgentWindow -Name $Name -Namespace $Namespace -Session $Session)) {
        throw "No window named '$Name' in psmux session '$Session' (namespace '$Namespace')."
    }
    & psmux @psArgs
    if ($LASTEXITCODE -ne 0) {
        throw "psmux kill-window failed with exit code $LASTEXITCODE"
    }
}

function Test-AgentWorkDirTrust {
    <#
    .SYNOPSIS
        True when Claude Code has accepted the workspace trust prompt for a directory.
    .DESCRIPTION
        Reads ~/.claude.json read-only. A directory counts as trusted when it, or any
        parent, has hasTrustDialogAccepted = true. Keys are compared ignoring case,
        because the file holds both 'D:/source/Atlas' and 'D:/source/atlas'. Never
        writes the file: Claude sessions rewrite it constantly, and a second writer
        could lose their changes.
    .PARAMETER WorkDir
        Directory to check.
    .PARAMETER ConfigPath
        Override for tests. Defaults to ~/.claude.json.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$WorkDir,
        [string]$ConfigPath = (Join-Path $HOME '.claude.json')
    )

    if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) {
        return $false
    }
    $config = Get-Content -Raw -LiteralPath $ConfigPath | ConvertFrom-Json -AsHashtable
    if (-not $config.projects) {
        return $false
    }
    $trusted = @($config.projects.Keys | Where-Object { $config.projects[$_].hasTrustDialogAccepted -eq $true })

    $dir = [System.IO.Path]::GetFullPath($WorkDir).TrimEnd('\', '/')
    while ($dir) {
        $key = $dir -replace '\\', '/'
        if ($trusted | Where-Object { $_ -ieq $key }) {
            return $true
        }
        $parent = [System.IO.Path]::GetDirectoryName($dir)
        if (-not $parent -or $parent -eq $dir) {
            break
        }
        $dir = $parent.TrimEnd('\', '/')
    }
    return $false
}

function Get-AgentPaneText {
    <#
    .SYNOPSIS
        The last non-blank lines of a spawned window's pane, without switching to it.
    .DESCRIPTION
        Runs psmux capture-pane on the window's active pane and returns the trailing
        non-blank lines as strings. Returns nothing when the window does not exist.
    .PARAMETER Name
        Window name, as shown by Get-AgentWindow.
    .PARAMETER Lines
        How many trailing non-blank lines to return. Default 5.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Name,
        [int]$Lines = 5,
        [string]$Namespace = $script:PsmuxNamespace,
        [string]$Session = $script:PsmuxSession
    )

    if (-not (Get-AgentWindow -Name $Name -Namespace $Namespace -Session $Session)) {
        return
    }
    $text = & psmux -L $Namespace capture-pane -p -t "${Session}:$Name"
    if ($LASTEXITCODE -ne 0) {
        throw "psmux capture-pane failed with exit code $LASTEXITCODE"
    }
    return Select-PaneContent -Text $text -Lines $Lines
}

function Select-PaneContent {
    # Claude Code's footer (rule lines, the empty input prompt, the permission-mode and
    # update hints) ends every pane, so it is dropped to leave the session's real output.
    param([string[]]$Text, [int]$Lines)
    $chrome = @(
        '^\s*[─━-]{10,}\s*$',
        '^\s*❯\s*$',
        'shift\+tab to cycle',
        '\? for shortcuts',
        'Update installed',
        'new messages \(ctrl\+End\)',
        'Compacted while idle'
    )
    return @($Text | Where-Object {
            $line = $_
            $line -and $line.Trim() -and -not ($chrome | Where-Object { $line -match $_ })
        } | ForEach-Object { $_.Trim() }) | Select-Object -Last $Lines
}

Set-Alias -Name spawn -Value Start-AgentSession
Export-ModuleMember -Function @('Start-AgentSession', 'Get-AgentKickoff', 'Get-AgentKickoffPalette', 'Get-AgentWindow', 'Get-AgentPane', 'Close-AgentWindow', 'Test-AgentWorkDirTrust', 'Get-AgentPaneText') -Alias 'spawn'

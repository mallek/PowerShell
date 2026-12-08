#
# Spawn PowerShell Module
# Launches a fresh agent CLI session in a new Windows Terminal tab,
# pointed at a self-contained handoff/kickoff file.
#

# The launch policy lives here and nowhere else. Skills, the Command Palette
# extension, and the shell all hand Start-AgentSession a kickoff file and let
# its header decide model, effort, work dir, window, and permissions.
$script:RockyRoot = Join-Path $HOME 'rocky'
$script:TrustedRoots = @($script:RockyRoot, 'D:\Skunkworks')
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

        Handoffs: WorkDir is rocky, Window is the slug, skip-permissions only for
        the forward authoring phases (brainstorm, plan, implement), effort high for
        brainstorm and plan unless the header says otherwise.

        Spawns: attended unless Mode starts with 'unattended'. Attended spawns run
        from rocky for its curated permissions. Unattended ones run with
        skip-permissions, from the kickoff's Workspace when it is trusted (rocky or
        under D:\Skunkworks), else from rocky. Window is agent-relay.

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
                ForEach-Object { Join-Path $script:RockyRoot "state\$_" } |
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
            $workDir = $script:RockyRoot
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
                SkipPermissions = -not $attended
                WorkDir = $workDir
                Window = $window
                Phase = $phase
            }
        }
    }
}

function Start-AgentSession {
    <#
    .SYNOPSIS
        Spawn a fresh Claude Code session in a new Windows Terminal tab.
    .DESCRIPTION
        Builds the wt.exe incantation that opens a new tab, sets the working
        directory (so the repo CLAUDE.md loads), and runs the agent CLI with an
        auto-submitting prompt that points the new session at its handoff file.
        The prompt is a fixed string so no free-text punctuation can break the
        launch. Run from PowerShell only.

        Only HandoffFile is required. Every launch setting defaults to what the
        kickoff's header implies (see Get-AgentKickoff); pass a parameter only to
        override it for this one launch.
    .PARAMETER HandoffFile
        Absolute path to the kickoff .md the new session reads. Must exist.
    .PARAMETER Model
        Target model tier: opus, sonnet, fable, or haiku. Default: the header.
    .PARAMETER WorkDir
        Absolute path to launch in (wt -d). Must exist. Default: the launch policy.
    .PARAMETER Effort
        Reasoning effort for the session: low, medium, high, or xhigh. Default: the
        header, else the CLI default. Independent of Model - Model sets the capability
        ceiling, Effort sets how much reasoning is spent under it.
        'max' is deliberately NOT accepted here: it is an in-session escalation, made
        by someone watching the work, not a level chosen blind at launch time.
    .PARAMETER Title
        Tab title. Defaults to the handoff file's base name.
    .PARAMETER Window
        Named Windows Terminal window. Default: the slug for a handoff, agent-relay
        for a spawn.
    .PARAMETER SkipPermissions
        Add --dangerously-skip-permissions. Default: the launch policy (unattended
        spawns and forward authoring phases). -SkipPermissions:$false forces it off.
    .PARAMETER NoRemoteControl
        Opt out of Remote Control. By default every session launches with
        --remote-control (named after the tab title) so it is findable and
        steerable from the app - the right default for phone/away work. Pass
        -NoRemoteControl for a truly fire-and-forget sweep, or on an account
        where Remote Control is not available.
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
        [ValidateSet('low', 'medium', 'high', 'xhigh')][string]$Effort,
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
    if (-not $PSBoundParameters.ContainsKey('SkipPermissions')) {
        $SkipPermissions = [switch]$kickoff.SkipPermissions
    }

    if (-not (Test-Path -LiteralPath $WorkDir -PathType Container)) {
        throw "WorkDir not found: $WorkDir"
    }

    $resolvedFile = (Resolve-Path -LiteralPath $HandoffFile).Path
    $resolvedDir = (Resolve-Path -LiteralPath $WorkDir).Path

    if (-not $Title) {
        $Title = [System.IO.Path]::GetFileNameWithoutExtension($resolvedFile)
    }

    $prompt = "Read $resolvedFile and do what it says."

    # Two inherited environment variables have to be corrected on the CLI's own
    # process, and both are set here in the child command rather than on this one.
    #
    # NO_COLOR: when spawn is launched from inside an agent tool call, the tool
    # environment has NO_COLOR=1 set and the new WT tab inherits it, so the spawned
    # CLI renders monochrome. A shell-launched tab (e.g. a keyboard macro) has no
    # NO_COLOR and is unaffected. Clear it and force truecolor: FORCE_COLOR=3 forces
    # the color level, COLORTERM=truecolor keeps the palette at 16m.
    #
    # CLAUDE_CODE_CHILD_SESSION: inherited the same way, and it makes the new
    # session's claude disable transcript persistence - it looks like a nested child
    # rather than a real interactive session, so the transcript is never written and
    # /resume can never recover it. Clear the marker and set the documented override.
    #
    # Setting these in the child command is only safe because of the -EncodedCommand
    # below. wt.exe treats ';' as its own command separator even inside a quoted
    # argument after '--', so a plain "set env; run claude" string gets split apart;
    # Base64 removes that constraint, which is why these do not need to mutate the
    # launching shell's own environment to take effect.
    $prep = "`$env:NO_COLOR=`$null; `$env:FORCE_COLOR='3'; `$env:COLORTERM='truecolor'; " +
            "`$env:CLAUDE_CODE_CHILD_SESSION=`$null; `$env:CLAUDE_CODE_FORCE_SESSION_PERSISTENCE='1'"

    $claude = "$prep; claude --model $Model"
    if ($Effort) {
        $claude += " --effort $Effort"
    }
    if ($SkipPermissions) {
        $claude += ' --dangerously-skip-permissions'
    }
    if (-not $NoRemoteControl) {
        # RC is on by default so the session is findable/steerable from the app.
        # The flag's name value is optional and the prompt is positional, so an
        # unnamed --remote-control would swallow the prompt as its name. Always
        # pass a name; sanitize so it cannot break the command-string quoting.
        $rcName = $Title -replace '[^A-Za-z0-9._-]', '-'
        $claude += " --remote-control $rcName"
    }
    $claude += " '$prompt'"

    # wt.exe treats ';' as its OWN command/tab separator, so a -Command string that
    # contains semicolons (the env prep does) gets shredded into multiple tabs before
    # pwsh ever sees it. Encode the whole command as Base64/UTF-16LE and pass it via
    # -EncodedCommand: the payload is pure alphanumerics, so no semicolon, quote, or
    # space survives to reach wt.exe's parser.
    $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($claude))

    $wtArgs = @(
        '-w', $Window,
        'new-tab',
        '-d', $resolvedDir,
        '--title', $Title,
        '--', 'pwsh.exe', '-NoExit', '-EncodedCommand', $encoded
    )

    # Human-readable rendering for confirm-first display only. Shows the DECODED
    # command the spawned pwsh will run, not the Base64 blob - the authoritative
    # launch is the $wtArgs splat above. PowerShell quotes those args natively, so
    # this string is an approximation, not a byte-exact copy of what runs.
    $displayArgs = @(
        '-w', $Window,
        'new-tab',
        '-d', $resolvedDir,
        '--title', $Title,
        '--', 'pwsh.exe', '-NoExit', '-Command', $claude
    )
    $display = 'wt.exe ' + (($displayArgs | ForEach-Object {
        if ($_ -match '\s') {
            '"' + $_ + '"'
        } else {
            $_
        }
    }) -join ' ')

    if ($DryRun) {
        return $display
    }

    & wt.exe @wtArgs
}

Set-Alias -Name spawn -Value Start-AgentSession
Export-ModuleMember -Function 'Start-AgentSession', 'Get-AgentKickoff' -Alias 'spawn'

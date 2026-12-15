#
# Marvin PowerShell Module
# MARVIN - Manages Appointments, Reads Various Important Notifications
# AI Chief of Staff
#

$script:MarvinHome = Join-Path $env:USERPROFILE 'marvin'

# Windows Terminal window that MARVIN and its spawned agent tabs share.
# Must match the Spawn module's default -Window, or `spawn` opens its tabs in a
# separate window instead of joining this session's tab group.
$script:MarvinWindow = 'agent-relay'

# psmux namespace and session for Start-MarvinSession -Psmux. Must match the Spawn
# module's $script:PsmuxNamespace / $script:PsmuxSession, or spawned windows land
# in a server MARVIN is not in.
$script:MarvinPsmuxNamespace = 'marvin'
$script:MarvinPsmuxSession = 'marvin'

function Show-MarvinBanner {
    Import-Module Write-Ascii -ErrorAction SilentlyContinue
    if (Get-Command Write-Ascii -ErrorAction SilentlyContinue) {
        Write-Ascii 'MARVIN' -ForegroundColor Yellow
    } else {
        Write-Host 'M A R V I N' -ForegroundColor Yellow
    }
    Write-Host '  AI Chief of Staff' -ForegroundColor DarkGray
    Write-Host ''
}

function marvin {
    <#
    .SYNOPSIS
        Launch MARVIN - AI Chief of Staff
    .DESCRIPTION
        Opens Claude Code in the MARVIN workspace directory, in the CURRENT shell and
        the current Windows Terminal window. Use this when a terminal is already open.
        To open MARVIN in the shared agent-relay window (so `spawn` tabs join it),
        use Start-MarvinSession / mstart instead.
        All arguments are forwarded to claude untouched.
    #>
    Show-MarvinBanner
    Set-Location $script:MarvinHome
    claude @args
}

function Start-MarvinSession {
    <#
    .SYNOPSIS
        Open MARVIN in the shared agent-relay Windows Terminal window.
    .DESCRIPTION
        Entry point for the keyboard macro and any desktop shortcut. Opens a tab in the
        named window (creating that window if it does not exist yet) and runs MARVIN in
        it.

        The point of the named window is that the Spawn module defaults to the same
        name, so `spawn` opens its agent tabs as siblings of this session rather than
        in a separate window. `wt -w <name>` targets an existing window by name and
        creates it when absent, which is why a session started any other way ends up
        somewhere else.

        Keep the window name here and in the Spawn module in sync. Putting it in the
        module rather than in the macro means it travels with the repo to every machine
        and the macro never needs editing again.
    .PARAMETER Window
        Named Windows Terminal window to open in. Defaults to agent-relay.
    .PARAMETER Name
        Remote Control name for the session. Defaults to MARVIN. The Spawn module names
        every session it launches, so without this the MARVIN session is the one tab in
        the group that is not findable or steerable from the app.
    .PARAMETER NoRemoteControl
        Opt out of Remote Control, matching the Spawn module's switch of the same name.
    .PARAMETER Psmux
        Run MARVIN as window 0 of a psmux session (namespace 'marvin', session
        'marvin') inside the Windows Terminal tab, instead of directly in the tab.
        Spawned sessions then open as sibling psmux windows, agent teams get split
        panes, and everything survives the terminal closing. Running it again while
        the session exists never starts a second MARVIN: with a tab already attached
        it brings that tab to the front, and with none it re-attaches in a new tab.
        Detaching (prefix + d) closes the tab and leaves every window running.
    .PARAMETER NoDispatch
        With -Psmux, skip starting the dispatch pane (Start-Dispatcher). The
        dispatcher starts only when the psmux session is created; re-attaching to an
        existing session never starts another. -NoDispatch also writes the marker file
        state\dispatcher\NODISPATCH under the MARVIN home so `/dispatch list` does not
        warn that the dispatcher is not running; a plain -Psmux launch removes it. If
        Start-Dispatcher throws, window 0 warns and appends a "dispatcher launch failed"
        line to state\dispatcher\log.md for `/dispatch list` to surface.
        Window 0's own pane is titled 'marvin', and after Start-Dispatcher the window
        gets pane-border-status top and pane-border-format ' #{pane_title} ' so the
        borders label the MARVIN and dispatch panes.
    .PARAMETER DryRun
        Return the command string without launching anything.
    #>
    [CmdletBinding()]
    param(
        [string]$Window = $script:MarvinWindow,
        [string]$Name = 'MARVIN',
        [switch]$NoRemoteControl,
        [switch]$Psmux,
        [switch]$NoDispatch,
        [switch]$DryRun
    )

    if (-not (Test-Path -LiteralPath $script:MarvinHome -PathType Container)) {
        throw "MARVIN home not found: $script:MarvinHome"
    }

    # Same inherited-environment corrections the Spawn module makes, for the same
    # reason: if this is invoked from inside an agent tool call, the tool environment
    # has NO_COLOR=1 and CLAUDE_CODE_CHILD_SESSION set, and the new tab inherits both -
    # the first renders MARVIN monochrome, the second makes its claude treat itself as a
    # nested child and skip writing a transcript, so the session can never be recovered
    # with /resume. Clear both and set the documented persistence override.
    $prep = "`$env:NO_COLOR=`$null; `$env:FORCE_COLOR='3'; `$env:COLORTERM='truecolor'; " +
            "`$env:CLAUDE_CODE_CHILD_SESSION=`$null; `$env:CLAUDE_CODE_FORCE_SESSION_PERSISTENCE='1'"

    # `marvin` forwards @args straight through to claude, so the Remote Control flag
    # rides that passthrough and the function itself needs no changes. Sanitize the
    # name the same way Spawn does, so it cannot break the command-string quoting.
    $marvin = 'marvin'
    if (-not $NoRemoteControl) {
        $rcName = $Name -replace '[^A-Za-z0-9._-]', '-'
        $marvin += " --remote-control $rcName"
    }

    $command = "$prep; $marvin"

    # Already open in a tab: go to that tab. A second one could only mirror it, since
    # psmux has one view per session. If the tab cannot be found, open one as before.
    if ($Psmux -and -not $DryRun -and (Get-MarvinPsmuxClientCount) -gt 0 -and (Show-MarvinTerminal)) {
        return
    }

    if ($Psmux) {
        # MARVIN's pane: quick profile (the banner is never seen behind claude), then
        # the same prep and launch as the plain path.
        $dispatcherDir = Join-Path $script:MarvinHome 'state\dispatcher'
        $noDispatchMarker = Join-Path $dispatcherDir 'NODISPATCH'
        $dispatchLog = Join-Path $dispatcherDir 'log.md'
        $target = "${script:MarvinPsmuxSession}:$script:MarvinPsmuxSession"
        $psmuxCmd = "psmux -L $script:MarvinPsmuxNamespace"
        $dispatchCall = "$psmuxCmd select-pane -t $target -T $script:MarvinPsmuxSession; "
        if (-not $NoDispatch) {
            $dispatchCall += 'try { Start-Dispatcher | Out-Null; ' +
                "$psmuxCmd set-option -t $target pane-border-status top; " +
                "$psmuxCmd set-option -t $target pane-border-format ' #{pane_title} '; " +
                'Write-Host ''dispatch pane started'' } catch { Write-Warning $_; ' +
                'Add-Content -LiteralPath ''' + $dispatchLog + ''' -Value (''- {0} dispatcher launch failed: {1}'' -f (Get-Date -Format ''yyyy-MM-dd HH:mm zzz''), ($_.ToString() -replace ''\s+'', '' '')) }; '
        }
        if (-not $DryRun) {
            if ($NoDispatch) {
                New-Item -ItemType Directory -Path $dispatcherDir -Force | Out-Null
                New-Item -ItemType File -Path $noDispatchMarker -Force | Out-Null
            } elseif (Test-Path -LiteralPath $noDispatchMarker) {
                Remove-Item -LiteralPath $noDispatchMarker -Force
            }
        }
        $inner = "$prep; `$env:PWSH_PROFILE_QUICK='1'; if (Test-Path -LiteralPath `$PROFILE) { . `$PROFILE }; $dispatchCall$marvin"
        $innerEncoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($inner))

        # The tab itself only hosts the psmux client, so it needs no profile and no
        # -NoExit: detaching ends the client and closes the tab. The prep runs here too
        # so a freshly started server inherits a clean environment, and TMUX is cleared
        # so psmux's nesting guard never mistakes this for a pane inside a session.
        # new-session -A attaches when the session already exists and ignores the
        # command, so a second mstart -Psmux never starts a second MARVIN.
        $command = "$prep; `$env:TMUX=`$null; psmux -L $script:MarvinPsmuxNamespace new-session -A " +
                   "-s $script:MarvinPsmuxSession -n $script:MarvinPsmuxSession -c '$script:MarvinHome' " +
                   "-- pwsh.exe -NoExit -NoProfile -EncodedCommand $innerEncoded"
        $displayCommand = "$prep; `$env:TMUX=`$null; psmux -L $script:MarvinPsmuxNamespace new-session -A " +
                          "-s $script:MarvinPsmuxSession -n $script:MarvinPsmuxSession -c '$script:MarvinHome' " +
                          "-- pwsh.exe -NoExit -NoProfile -Command `"$inner`""
        $shellArgs = @('pwsh.exe', '-NoProfile')
    } else {
        $displayCommand = $command
        $shellArgs = @('pwsh.exe', '-NoExit')
    }

    # wt.exe treats ';' as its own command/tab separator even inside a quoted argument
    # after '--', so the multi-statement command above would be shredded into extra
    # tabs. Base64/UTF-16LE encode it: the payload is pure alphanumerics, so nothing
    # survives to reach wt.exe's parser.
    $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($command))

    $wtArgs = @(
        '-w', $Window,
        'new-tab',
        '-d', $script:MarvinHome,
        '--title', 'MARVIN',
        '--'
    ) + $shellArgs + @('-EncodedCommand', $encoded)

    if ($DryRun) {
        # Human-readable rendering only - shows the DECODED command, not the Base64 blob.
        $displayArgs = @(
            '-w', $Window,
            'new-tab',
            '-d', $script:MarvinHome,
            '--title', 'MARVIN',
            '--'
        ) + $shellArgs + @('-Command', $displayCommand)
        return 'wt.exe ' + (($displayArgs | ForEach-Object {
            if ($_ -match '\s') {
                '"' + $_ + '"'
            } else {
                $_
            }
        }) -join ' ')
    }

    & wt.exe @wtArgs
}

function Start-Dispatcher {
    <#
    .SYNOPSIS
        Open the dispatch watcher as the right-hand pane of window 0 of the marvin
        psmux session.
    .DESCRIPTION
        Thin wrapper over Spawn's Start-AgentSession: launches a Claude session in a
        pane titled 'dispatch' split 40% wide from window 'marvin' (window 0), without
        taking focus, or with -Window in a psmux window named 'dispatch'. It is
        seeded from dispatch\kickoff.md in the MARVIN
        home, with permissions skipped and the draft-only profile
        dispatch\settings-draft.json applied through --settings (the dispatcher reads
        untrusted Slack text and never writes to Jira). Start-MarvinSession -Psmux calls
        this before launching MARVIN.
    .PARAMETER Model
        Model for the watcher session. Defaults to sonnet.
    .PARAMETER Effort
        Reasoning effort for the watcher session. Defaults to medium.
    .PARAMETER Window
        Open the dispatcher as its own psmux window named 'dispatch' instead of a
        pane of window 0.
    .PARAMETER DryRun
        Return the command string without launching anything.
    #>
    [CmdletBinding()]
    param(
        [ValidateSet('opus', 'sonnet', 'fable', 'haiku')]
        [string]$Model = 'sonnet',
        [ValidateSet('low', 'medium', 'high', 'xhigh')]
        [string]$Effort = 'medium',
        [switch]$Window,
        [switch]$DryRun
    )

    $paneArgs = @{}
    if (-not $Window) {
        $paneArgs = @{ Pane = $true; PaneTarget = $script:MarvinPsmuxSession }
    }
    Start-AgentSession -HandoffFile "$script:MarvinHome\dispatch\kickoff.md" -Model $Model -Effort $Effort `
        -WorkDir $script:MarvinHome -Title dispatch -Backend psmux `
        -Settings "$script:MarvinHome\dispatch\settings-draft.json" -DryRun:$DryRun @paneArgs
}

function Stop-MarvinSession {
    <#
    .SYNOPSIS
        Stop the marvin psmux session: MARVIN, the dispatcher, and every spawned window.
    .DESCRIPTION
        Runs psmux -L marvin kill-session -t marvin. Kills only that one session in
        the marvin namespace and never the server: a bare kill-server hits the
        default namespace and kill-server -a hits every one.
        Without -Force it first lists every pane of every window and refuses when a
        claude (node) process is still running anywhere other than the panes titled
        'marvin' or 'dispatch' or the window named 'dispatch', because that is a
        spawn still working.
    .PARAMETER Force
        Skip the running-spawn check.
    .PARAMETER DryRun
        Return the command string without running it or checking panes.
    #>
    [CmdletBinding()]
    param(
        [switch]$Force,
        [switch]$DryRun
    )

    $ns = $script:MarvinPsmuxNamespace
    $session = $script:MarvinPsmuxSession
    $psArgs = @('-L', $ns, 'kill-session', '-t', $session)
    if ($DryRun) {
        return 'psmux ' + ($psArgs -join ' ')
    }

    $windows = @(Get-AgentWindow -Namespace $ns -Session $session)
    if (-not $windows) {
        throw "psmux session '$session' not found in namespace '$ns'."
    }

    if (-not $Force) {
        $running = @(Get-RunningSpawnPane -Windows $windows -Namespace $ns -Session $session)
        if ($running) {
            throw ("Refusing to stop: spawned sessions are still running. Close them or pass -Force.`n" + ($running -join "`n"))
        }
    }

    & psmux @psArgs
    if ($LASTEXITCODE -ne 0) {
        throw "psmux kill-session failed with exit code $LASTEXITCODE"
    }
}

function Get-RunningSpawnPane {
    param(
        [Parameter(Mandatory)][object[]]$Windows,
        [Parameter(Mandatory)][string]$Namespace,
        [Parameter(Mandatory)][string]$Session
    )

    $exempt = @($Session, 'dispatch')
    foreach ($w in $Windows) {
        if ($w.Name -eq 'dispatch') {
            continue
        }
        foreach ($p in @(Get-AgentPane -Window $w.Name -Namespace $Namespace -Session $Session)) {
            if ($p.Command -match '^(node|claude)(\.exe)?$' -and $p.Title -notin $exempt) {
                '{0} {1} ({2}, title {3})' -f $w.Name, $p.Id, $p.Command, $p.Title
            }
        }
    }
}

function Get-MarvinPsmuxWindow {
    # Every window of the marvin psmux session, or nothing when it is not running.
    if (-not (Get-Command psmux -ErrorAction SilentlyContinue)) {
        return
    }

    # The name comes last: it is the one field that could contain the separator.
    $format = '#{window_index}|#{window_active}|#{window_panes}|#{pane_dead}|#{pane_current_command}|#{window_name}'
    $lines = & psmux -L $script:MarvinPsmuxNamespace list-windows -t $script:MarvinPsmuxSession -F $format 2>$null
    if ($LASTEXITCODE -ne 0) {
        return
    }

    foreach ($line in @($lines | Where-Object { $_ })) {
        $f = $line -split '\|', 6
        [pscustomobject]@{
            Index   = [int]$f[0]
            Active  = ($f[1] -eq '1')
            Panes   = [int]$f[2]
            Dead    = ($f[3] -eq '1')
            Command = $f[4]
            Name    = $f[5]
        }
    }
}

function Get-MarvinPsmuxClientCount {
    # How many terminals are attached to the session right now. One line per client.
    if (-not (Get-Command psmux -ErrorAction SilentlyContinue)) {
        return 0
    }
    $lines = & psmux -L $script:MarvinPsmuxNamespace list-clients -t $script:MarvinPsmuxSession 2>$null
    if ($LASTEXITCODE -ne 0) {
        return 0
    }
    return @($lines | Where-Object { $_ -and $_.Trim() }).Count
}

function Show-MarvinTerminal {
    # Bring the Windows Terminal tab that hosts the psmux client to the front: select
    # the tab, then raise its window. Returns $false when there is no such tab.
    # The tab is found by the title Start-MarvinSession and Show-MarvinWindow give it;
    # Windows Terminal is one process for all its windows, so a process id cannot tell
    # them apart.
    param(
        [string]$Title = 'MARVIN',
        [switch]$FindOnly
    )

    try {
        Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes -ErrorAction Stop
    } catch {
        return $false
    }
    $element = [System.Windows.Automation.AutomationElement]
    $scope = [System.Windows.Automation.TreeScope]
    $isWindow = [System.Windows.Automation.PropertyCondition]::new($element::ClassNameProperty, 'CASCADIA_HOSTING_WINDOW_CLASS')
    $isTab = [System.Windows.Automation.AndCondition]::new(
        [System.Windows.Automation.PropertyCondition]::new($element::ControlTypeProperty, [System.Windows.Automation.ControlType]::TabItem),
        [System.Windows.Automation.PropertyCondition]::new($element::NameProperty, $Title))

    foreach ($window in $element::RootElement.FindAll($scope::Children, $isWindow)) {
        $tab = $window.FindFirst($scope::Descendants, $isTab)
        if (-not $tab) {
            continue
        }
        if ($FindOnly) {
            return $true
        }

        $select = $null
        if ($tab.TryGetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern, [ref]$select) -and -not $select.Current.IsSelected) {
            $select.Select()
        }

        if (-not ('MarvinModule.Foreground' -as [type])) {
            # Windows lets a background process take the foreground only if it was the
            # last to send input, so when the plain call is refused an Alt key is held
            # across a second try.
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace MarvinModule {
    public static class Foreground {
        [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr window);
        [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] static extern bool IsIconic(IntPtr window);
        [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr window, int command);
        [DllImport("user32.dll")] static extern void keybd_event(byte key, byte scan, uint flags, UIntPtr extra);
        public static bool Raise(IntPtr window) {
            if (IsIconic(window)) {
                ShowWindow(window, 9);
            }
            SetForegroundWindow(window);
            if (GetForegroundWindow() == window) {
                return true;
            }
            keybd_event(0x12, 0, 0, UIntPtr.Zero);
            SetForegroundWindow(window);
            keybd_event(0x12, 0, 2, UIntPtr.Zero);
            return GetForegroundWindow() == window;
        }
    }
}
'@
        }
        return [MarvinModule.Foreground]::Raise([IntPtr]$window.Current.NativeWindowHandle)
    }

    return $false
}

function Show-MarvinWindow {
    <#
    .SYNOPSIS
        Switch MARVIN's psmux session to one of its windows and bring it forward.
    .DESCRIPTION
        The action behind Marvin: Windows in the Command Palette: the palette's
        version of prefix + w. psmux has one view per session: every terminal
        attached to it shows the same window, so a second tab can only ever mirror the
        first. This therefore selects the window in the session and brings the
        attached Windows Terminal tab to the front. It opens a tab only when no
        terminal is attached yet. It never starts or stops anything inside the session.
    .PARAMETER Name
        The window's name, as Get-AgentWindow and the psmux status bar show it.
    .PARAMETER NewTab
        Open an attached tab even when one already exists. Both tabs then show the
        same window.
    .PARAMETER DryRun
        Return the commands without running them.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, Position = 0)][string]$Name,
        [switch]$NewTab,
        [switch]$DryRun
    )

    $ns = $script:MarvinPsmuxNamespace
    $session = $script:MarvinPsmuxSession
    $windows = @(Get-MarvinPsmuxWindow)
    if (-not $windows) {
        throw "MARVIN's psmux session is not running. Start it with Marvin: Open (mstart -Psmux)."
    }
    $window = $windows | Where-Object Name -eq $Name | Select-Object -First 1
    if (-not $window) {
        throw "No window named '$Name' in MARVIN's psmux session. It may have closed."
    }

    # By index, read a moment ago: a name could hold characters psmux reads as a target.
    $selectArgs = @('-L', $ns, 'select-window', '-t', "${session}:$($window.Index)")
    $attach = $NewTab -or (Get-MarvinPsmuxClientCount) -eq 0

    # TMUX is cleared so psmux's nesting guard never mistakes the tab for a pane.
    $command = "`$env:TMUX=`$null; psmux -L $ns attach-session -t $session"
    $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($command))
    $wtHead = @('-w', $script:MarvinWindow, 'new-tab', '-d', $script:MarvinHome, '--title', 'MARVIN', '--', 'pwsh.exe', '-NoProfile')

    if ($DryRun) {
        $lines = @('psmux ' + ($selectArgs -join ' '))
        if (-not $attach) {
            $lines += 'bring the Windows Terminal tab titled MARVIN to the front'
        } else {
            $lines += 'wt.exe ' + ((($wtHead + @('-Command', $command)) | ForEach-Object {
                if ($_ -match '\s') {
                    '"' + $_ + '"'
                } else {
                    $_
                }
            }) -join ' ')
        }
        return $lines
    }

    & psmux @selectArgs
    if ($LASTEXITCODE -ne 0) {
        throw "psmux select-window failed with exit code $LASTEXITCODE"
    }
    if ($attach) {
        & wt.exe @($wtHead + @('-EncodedCommand', $encoded))
    } else {
        # The window is selected either way; a tab that cannot be found is not an error.
        Show-MarvinTerminal | Out-Null
    }
}

function Get-MarvinWindowPalette {
    <#
    .SYNOPSIS
        The windows of MARVIN's psmux session as a Command Palette list (JSON).
    .DESCRIPTION
        The list command behind Marvin: Windows. The profile repo's README, "Command
        Palette commands", has the shape. Enter on an item runs Show-MarvinWindow.
    #>
    [CmdletBinding()]
    param()

    $windows = @(Get-MarvinPsmuxWindow)
    if (-not $windows) {
        return @{
            subtitle = 'not running'
            items = @(@{
                    title = 'MARVIN is not running'
                    subtitle = 'Enter starts it in psmux'
                    icon = 'E756'
                    run = 'Start-MarvinSession -Psmux'
                })
        } | ConvertTo-Json -Depth 6 -Compress
    }

    $clients = Get-MarvinPsmuxClientCount
    $onEnter = if ($clients -gt 0) {
        'Enter switches the session to this window and brings its tab to the front. A tab is already attached, so no new one opens.'
    } else {
        'Enter switches the session to this window and opens a tab attached to it.'
    }

    $items = @(foreach ($window in $windows) {
            $quoted = "'" + [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($window.Name) + "'"
            $run = "Show-MarvinWindow -Name $quoted"
            $tags = @()
            if ($window.Active) {
                $tags += @{ text = 'showing'; color = '#E08A2E' }
            }
            if ($window.Dead) {
                $tags += @{ text = 'ended' }
            }

            @{
                title = $window.Name
                subtitle = "window $($window.Index), $($window.Panes) $(if ($window.Panes -eq 1) { 'pane' } else { 'panes' }), $($window.Command)"
                icon = 'E756'
                tags = $tags
                details = @(
                    "- **Window:** $($window.Index)"
                    "- **Panes:** $($window.Panes)"
                    "- **Running:** $($window.Command)$(if ($window.Dead) { ' (ended)' })"
                    ''
                    $onEnter
                    ''
                    'psmux has one view per session, so every attached tab shows the same window.'
                ) -join "`n"
                run = $run
                more = @(
                    @{ title = 'Open another attached tab'; icon = 'E8A7'; run = "$run -NewTab" }
                    @{ title = 'Copy name'; copy = $window.Name }
                )
            }
        })

    @{
        subtitle = "$($windows.Count) $(if ($windows.Count -eq 1) { 'window' } else { 'windows' }), $clients $(if ($clients -eq 1) { 'tab' } else { 'tabs' }) attached"
        items = $items
    } | ConvertTo-Json -Depth 6 -Compress
}

function mcode {
    <#
    .SYNOPSIS
        Open MARVIN in your IDE (Cursor, VS Code, etc.)
    .DESCRIPTION
        Opens the MARVIN workspace in your default code editor.
    #>
    Set-Location $script:MarvinHome
    code .
}

Set-Alias -Name mstart -Value Start-MarvinSession
Set-Alias -Name mdispatch -Value Start-Dispatcher
Set-Alias -Name mstop -Value Stop-MarvinSession
Export-ModuleMember -Function @('marvin', 'mcode', 'Show-MarvinBanner', 'Start-Dispatcher', 'Start-MarvinSession', 'Stop-MarvinSession', 'Show-MarvinWindow', 'Get-MarvinWindowPalette') -Alias @('mstart', 'mdispatch', 'mstop')

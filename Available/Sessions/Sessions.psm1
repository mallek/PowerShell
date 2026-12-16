#
# Sessions PowerShell Module
# Which Claude Code sessions are waiting, and a way to get to them.
#

$script:ParkedAfter = [timespan]::FromDays(1)
$script:GroupOrder = @('Needs you', 'Your turn', 'Working', 'Parked')

function Get-ClaudeStateFolder {
    $root = if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $HOME '.claude' }
    return Join-Path $root 'sessions'
}

function Invoke-ClaudeAgents {
    $text = & claude agents --json 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "claude agents --json failed: $($text -join ' ')"
    }
    return ($text | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }) -join "`n"
}

function Get-ClaudeStateFile {
    # Claude Code's own record of a running session. Undocumented, so everything read
    # from it is optional: the list works without it and only loses the ages.
    param($ProcessId, [string]$SessionId)

    if (-not $ProcessId) {
        return
    }
    try {
        $state = Get-Content -Raw -LiteralPath (Join-Path (Get-ClaudeStateFolder) "$ProcessId.json") -ErrorAction Stop |
            ConvertFrom-Json -ErrorAction Stop
    } catch {
        return
    }
    # Windows reuses process ids, so an old file can belong to another session.
    if ($state.sessionId -eq $SessionId) {
        return $state
    }
}

function Get-ClaudeSession {
    <#
    .SYNOPSIS
        Every open Claude Code session on this machine, the ones waiting for you first.
    .DESCRIPTION
        Reads `claude agents --json`. Group is one of:
          Needs you  waiting on a permission prompt, a question or a dialog, or blocked
          Your turn  finished its turn within the last day
          Working    busy
          Parked     idle for more than a day
        A question asked as plain text counts as Your turn, because Claude Code reports
        that session as idle. Sessions inside WSL are not listed.

        Throws when the answer cannot be read, so a broken read never looks like
        "nothing is waiting".
    .EXAMPLE
        Get-ClaudeSession | Where-Object Group -eq 'Needs you'
    #>
    [CmdletBinding()]
    param()

    $text = "$(Invoke-ClaudeAgents)".Trim()
    $problem = 'claude agents --json gave an answer this module cannot read. Claude Code may have changed it.'
    if (-not $text.StartsWith('[')) {
        throw $problem
    }
    try {
        $sessions = @($text | ConvertFrom-Json -ErrorAction Stop)
    } catch {
        throw $problem
    }

    $now = [DateTimeOffset]::UtcNow
    $found = foreach ($session in $sessions) {
        if (-not $session.sessionId -or -not ($session.status -or $session.state)) {
            throw $problem
        }

        $state = Get-ClaudeStateFile -ProcessId $session.pid -SessionId $session.sessionId
        $since = $null
        if ($state.statusUpdatedAt -is [long]) {
            $since = [DateTimeOffset]::FromUnixTimeMilliseconds($state.statusUpdatedAt)
        }

        $status = if ($session.status) { $session.status } else { $session.state }
        $group = if ($session.status -eq 'waiting' -or $session.state -eq 'blocked') {
            'Needs you'
        } elseif ($status -in 'busy', 'working') {
            'Working'
        } elseif ($status -eq 'idle' -and $since -and ($now - $since) -gt $script:ParkedAfter) {
            'Parked'
        } else {
            'Your turn'
        }
        $reason = switch ($group) {
            'Needs you' { if ($session.waitingFor) { $session.waitingFor } else { 'needs an answer' } }
            'Working' { 'working' }
            'Parked' { 'idle' }
            default { if ($status -in 'idle', 'done') { 'finished its turn' } else { $status } }
        }

        [pscustomobject]@{
            Name       = if ($session.name) { $session.name } elseif ($session.cwd) { Split-Path -Leaf $session.cwd } else { $session.sessionId }
            Group      = $group
            Reason     = $reason
            Since      = $since
            Kind       = $session.kind
            WorkDir    = $session.cwd
            ProcessId  = $session.pid
            SessionId  = $session.sessionId
            AttachId   = $session.id
            # Claude Code made this name up and has not put it on the tab.
            Unnamed    = $state.nameSource -eq 'derived'
        }
    }

    $found | Sort-Object @{ Expression = { $script:GroupOrder.IndexOf($_.Group) } },
        @{ Expression = {
                # Longest wait first, but the one that finished last first. No time goes last.
                if (-not $_.Since) {
                    [long]::MaxValue
                } elseif ($_.Group -in 'Needs you', 'Working') {
                    $_.Since.UtcTicks
                } else {
                    -$_.Since.UtcTicks
                }
            }
        }
}

function Format-SessionAge {
    param([timespan]$Age)

    if ($Age.TotalHours -lt 1) {
        return "$([Math]::Max(0, [int][Math]::Floor($Age.TotalMinutes)))m"
    }
    if ($Age.TotalDays -lt 1) {
        return "$([int][Math]::Floor($Age.TotalHours))h"
    }
    return "$([int][Math]::Floor($Age.TotalDays))d"
}

function ConvertTo-QuotedLiteral {
    param([string]$Text)
    return "'" + [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($Text) + "'"
}

function Get-ClaudeSessionPalette {
    <#
    .SYNOPSIS
        The open Claude Code sessions as a Command Palette list (JSON).
    .DESCRIPTION
        The list command behind Claude: Sessions. README, "Command Palette commands", has the
        shape. Enter on an item runs Show-ClaudeSession.
    #>
    [CmdletBinding()]
    param()

    $icons = @{ 'Needs you' = 'E7BA'; 'Your turn' = 'E73E'; 'Working' = 'E768'; 'Parked' = 'E708' }
    $sessions = @(Get-ClaudeSession)
    $items = @(foreach ($session in $sessions) {
            $subtitle = $session.Reason
            if ($session.Since) {
                $subtitle += ", $(Format-SessionAge ([DateTimeOffset]::UtcNow - $session.Since))"
            }
            $tags = @()
            if ($session.WorkDir) {
                $tags += @{ text = Split-Path -Leaf $session.WorkDir }
            }
            if ($session.Kind -eq 'background') {
                $tags += @{ text = 'background' }
            }
            @{
                title = $session.Name
                subtitle = $subtitle
                section = $session.Group
                icon = $icons[$session.Group]
                tags = $tags
                run = "Show-ClaudeSession -Id $(ConvertTo-QuotedLiteral $session.SessionId)"
                more = @(
                    @{ title = 'Copy name'; copy = $session.Name }
                )
            }
        })
    $subtitle = 'none open'
    if ($items) {
        $waiting = @($sessions | Where-Object Group -eq 'Needs you').Count
        $turn = @($sessions | Where-Object Group -eq 'Your turn').Count
        $subtitle = "$waiting $(if ($waiting -eq 1) { 'needs' } else { 'need' }) you, $turn your turn"
    } else {
        $items = @(@{ title = 'No Claude sessions are open' })
    }

    @{
        subtitle = $subtitle
        # These files change when a session changes state, not while it works.
        watch = @(Get-ClaudeStateFolder | Where-Object { Test-Path -LiteralPath $_ -PathType Container })
        items = $items
    } | ConvertTo-Json -Depth 6 -Compress
}

function Get-TerminalTab {
    # Every tab of every Windows Terminal window. Reading them moves nothing.
    Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes -ErrorAction Stop
    $element = [System.Windows.Automation.AutomationElement]
    $scope = [System.Windows.Automation.TreeScope]
    $isWindow = [System.Windows.Automation.PropertyCondition]::new($element::ClassNameProperty, 'CASCADIA_HOSTING_WINDOW_CLASS')
    $isTab = [System.Windows.Automation.PropertyCondition]::new($element::ControlTypeProperty, [System.Windows.Automation.ControlType]::TabItem)
    foreach ($window in $element::RootElement.FindAll($scope::Children, $isWindow)) {
        foreach ($tab in $window.FindAll($scope::Descendants, $isTab)) {
            [pscustomobject]@{ Title = $tab.Current.Name; Tab = $tab; Window = $window.Current.NativeWindowHandle }
        }
    }
}

function Select-TerminalTab {
    # Selects the tab and raises its window. $false when Windows refuses the raise.
    param([Parameter(Mandatory)]$Tab)

    $Tab.Tab.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select()

    # Same approach as the Marvin module's Show-MarvinTerminal: a background process may
    # take the foreground only if it sent the last input, so when the plain call is
    # refused, an Alt key is held across a second try.
    if (-not ('SessionsModule.Foreground' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace SessionsModule {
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
    return [SessionsModule.Foreground]::Raise([IntPtr]$Tab.Window)
}

function Test-InPsmux {
    param($ProcessId)

    $process = if ($ProcessId) { Get-Process -Id $ProcessId -ErrorAction SilentlyContinue }
    for ($i = 0; $process -and $i -lt 10; $i++) {
        if ($process.Name -in 'psmux', 'pmux', 'tmux') {
            return $true
        }
        $process = $process.Parent
    }
    return $false
}

function Get-PsmuxWindowName {
    # Every name a session can be known by in MARVIN's psmux session: the window's, and
    # the title of each of its panes.
    foreach ($window in @(Get-AgentWindow)) {
        [pscustomobject]@{ Window = $window.Name; Name = $window.Name }
        foreach ($pane in @(Get-AgentPane -Window $window.Name)) {
            [pscustomobject]@{ Window = $window.Name; Name = $pane.Title }
        }
    }
}

function Show-PsmuxWindow {
    param([Parameter(Mandatory)][string]$Name)

    if (-not (Get-Command Show-MarvinWindow -ErrorAction SilentlyContinue)) {
        throw "This session is in psmux window '$Name'. Switching to it needs the Marvin module, which is not enabled here."
    }
    Show-MarvinWindow -Name $Name
}

function Show-ClaudeSession {
    <#
    .SYNOPSIS
        Go to an open Claude Code session.
    .DESCRIPTION
        Selects the session's Windows Terminal tab and brings the window forward, or
        switches MARVIN's psmux session to its window. A background session has neither,
        so it opens in a new tab attached to it.

        Sessions are matched by name, because Windows Terminal runs every tab in one
        process. When two tabs have the same name it stops instead of guessing.
    .PARAMETER Id
        The session id, as Get-ClaudeSession returns it.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory, Position = 0)][string]$Id)

    # Read again: Claude Code renames sessions as they go, and tabs follow.
    $session = Get-ClaudeSession | Where-Object SessionId -eq $Id | Select-Object -First 1
    if (-not $session) {
        throw 'That session has closed.'
    }
    $name = $session.Name

    if ($session.Kind -eq 'background') {
        if (-not $session.AttachId) {
            throw "Claude Code gave no id to attach to for the background session '$name'."
        }
        $command = "claude attach $(ConvertTo-QuotedLiteral $session.AttachId)"
        $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($command))
        # wt reads ; as the start of another command.
        $wtArgs = @('-w', '0', 'new-tab', '--title', ($name -replace ';', ','), '--suppressApplicationTitle',
            '-d', $session.WorkDir, '--', 'pwsh.exe', '-NoExit', '-NoProfile', '-EncodedCommand', $encoded)
        & wt.exe @wtArgs
        return
    }

    if (Test-InPsmux -ProcessId $session.ProcessId) {
        # Spawn gives windows and panes the session's name with these characters replaced.
        $safeName = $name -replace '[^A-Za-z0-9._-]', '-'
        $windows = @(Get-PsmuxWindowName | Where-Object { $_.Name -in $name, $safeName } |
                Select-Object -ExpandProperty Window -Unique)
        if ($windows.Count -ne 1) {
            throw "'$name' runs in psmux, but $($windows.Count) of its windows have that name."
        }
        Show-PsmuxWindow -Name $windows[0]
        return
    }

    $titles = @($name)
    if ($session.Unnamed) {
        $titles += 'Claude Code'
    }
    # Claude Code puts a status symbol and a space before the name.
    $tabs = @(Get-TerminalTab | Where-Object {
            $_.Title -in $titles -or ($_.Title -match '^[^\p{L}\p{N}\s]{1,2}\s+(.+)$' -and $Matches[1] -in $titles)
        })
    if ($tabs.Count -eq 0) {
        throw "Windows Terminal has no tab named '$name'. It may be in another program, or its tab was renamed."
    }
    if ($tabs.Count -gt 1) {
        throw "$($tabs.Count) tabs are named '$($titles[-1])', so it is not clear which one to open."
    }
    if (-not (Select-TerminalTab -Tab $tabs[0])) {
        throw "Selected the tab '$name', but Windows would not bring its window forward."
    }
}

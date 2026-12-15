# Guard: don't load in NuGet console
if (Get-Module NuGet) { return }

# Quick mode: agent launchers (spawn, mstart) set PWSH_PROFILE_QUICK=1 before
# dot-sourcing this profile. Nobody sees the banner in an agent pane, and the
# interactive-only extras are dead weight there, so skip them. Everything a person
# needs once the agent exits and the pane is theirs (prompt, git status, fnm,
# modules) still loads.
$ProfileQuick = $env:PWSH_PROFILE_QUICK -eq '1'

# Restore ANSI color when launched from a non-interactive parent (e.g. spawned
# Windows Terminal tabs), where PowerShell mis-detects the console at startup and
# comes up in PlainText, stripping color from the banner/prompt. No-op in normal
# interactive tabs (already Ansi) and when output is genuinely redirected.
if ($PSStyle -and $PSStyle.OutputRendering -eq 'PlainText' -and -not [Console]::IsOutputRedirected) {
    $PSStyle.OutputRendering = 'Ansi'
}

# ---------------------------------------------------------------------------
# Settings
# ---------------------------------------------------------------------------
$MaximumHistoryCount = 512
$FormatEnumerationLimit = 100

# ---------------------------------------------------------------------------
# Path
# ---------------------------------------------------------------------------
$vsPath = 'C:\Program Files\Microsoft Visual Studio\2022\Enterprise\Common7\IDE\'
if ((Test-Path $vsPath) -and (-not $env:Path.Contains($vsPath))) {
    $env:Path += ';' + $vsPath
}

# fnm - Fast Node Manager
if (Get-Command fnm -ErrorAction SilentlyContinue) {
    fnm env --use-on-cd --shell powershell | Out-String | Invoke-Expression
}

# ---------------------------------------------------------------------------
# Scripts
# ---------------------------------------------------------------------------
$scriptsPath = Join-Path $PSScriptRoot "Scripts"
if (Test-Path $scriptsPath) {
    Resolve-Path "$scriptsPath\*.ps1" |
        Where-Object { -not $_.ProviderPath.Contains(".Tests.") } |
        Where-Object { -not ($ProfileQuick -and (Split-Path -Leaf $_.ProviderPath) -eq 'Banner.ps1') } |
        ForEach-Object { . $_.ProviderPath }
}

# ---------------------------------------------------------------------------
# Modules
# ---------------------------------------------------------------------------
if ($host.Name -eq 'ConsoleHost') {
    Import-Module PSReadLine
    Set-PSReadLineOption -MaximumHistoryCount 4000
    Set-PSReadLineOption -ShowToolTips
    Set-PSReadLineKeyHandler -Key UpArrow -Function HistorySearchBackward
    Set-PSReadLineKeyHandler -Key DownArrow -Function HistorySearchForward
    Set-PSReadLineKeyHandler -Key Tab -Function MenuComplete
    Set-PSReadLineKeyHandler -Chord 'Shift+Tab' -Function Complete
}

# Available\ holds every module; this machine's role and switches decide which are
# linked into Modules\. On-demand ones autoload on first use; startup ones load here.
#   Get-ProfileModule, Enable-ProfileModule X, Disable-ProfileModule X
Import-Module (Join-Path $PSScriptRoot 'Core\ProfileModules.psm1')
Sync-ProfileModule
$machineFile = Get-MachineFilePath
if (-not $ProfileQuick -and -not (Test-Path -LiteralPath $machineFile)) {
    Write-Host 'No machine role set, so only the shared modules are on. Run: Set-ProfileMachine desktop | work | cabinet' -ForegroundColor Yellow
}

try {
    $startupModules = @((Get-ProfileModule | Where-Object { $_.Enabled -and $_.Load -eq 'startup' }).Name)
} catch {
    $startupModules = @()   # modules.json is unreadable; Sync-ProfileModule has just said so
}
foreach ($mod in $startupModules) {
    if ($ProfileQuick -and $mod -eq 'PSFzf') {
        continue
    }
    $modPath = Join-Path $PSScriptRoot "Modules\$mod"
    if (-not (Test-Path -LiteralPath $modPath)) {
        Write-Warning "Profile module '$mod' not found -- skipping. Check Available\$mod, then run Sync-ProfileModule"
        continue
    }
    try {
        Import-Module $modPath -ErrorAction Stop
    } catch {
        Write-Warning "Profile module '$mod' failed to import: $($_.Exception.Message)"
    }
}

# fzf fuzzy finder key bindings (install: winget install junegunn.fzf)
if (Get-Module PSFzf) {
    Set-PsFzfOption -PSReadlineChordProvider 'Ctrl+T' -PSReadlineChordReverseHistory 'Ctrl+R'
    Set-PSReadLineKeyHandler -Key Ctrl+r -ScriptBlock { Invoke-FuzzyHistory }
    Set-PSReadLineKeyHandler -Key Ctrl+t -ScriptBlock { Invoke-FuzzySetLocation }
}

# ---------------------------------------------------------------------------
# Aliases
# ---------------------------------------------------------------------------
Set-Alias unset Remove-Variable
Set-Alias mo    Measure-Object
Set-Alias eval  Invoke-Expression
Set-Alias n     code
Set-Alias vi    code
Set-Alias krak  kraken

if (Get-Command devenv.exe -ErrorAction SilentlyContinue) {
    Set-Alias vs devenv.exe
}

function which($cmd) { (Get-Command $cmd).Definition }

Remove-Item alias:ls -ErrorAction SilentlyContinue
# eza for display, same aliases as WSL zsh. gci / dir still return objects for pipelines.
if (Get-Command eza -ErrorAction SilentlyContinue) {
    function ls   { eza -a --icons --group-directories-first @args }
    function ll   { eza -l --icons --git --group-directories-first @args }
    function la   { eza -la --icons --git --group-directories-first @args }
    function tree { eza --tree --icons @args }
} else {
    function ls { Get-ChildItem -Force @args }
}

# ---------------------------------------------------------------------------
# Prompt
# ---------------------------------------------------------------------------
Set-Variable -Scope Global WindowTitle ''

function prompt {
    $pathObj = Get-Location
    $path    = $pathObj.Path
    $drive   = $pathObj.Drive.Name

    if (-not $drive) {
        if ($path.Contains('::')) { $path = $pathObj.ProviderPath }
        if ($path -match "^\\\\([^\\]+)\\") { $drive = $matches[1] }
    }

    $currentUser    = [Security.Principal.WindowsPrincipal]([Security.Principal.WindowsIdentity]::GetCurrent())
    $isAdminProcess = $currentUser.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    $adminHeader    = if ($isAdminProcess) { 'Administrator: ' } else { '' }

    if (-not (Get-Module NuGet)) {
        $title = "$adminHeader$path"
        if ($WindowTitle) { $title += " - $WindowTitle" }
        try { $host.ui.rawUi.windowTitle = $title } catch { }
        $path = [IO.Path]::GetFileName($path)
        if (-not $path) { $path = '\' }
    }

    if ($NestedPromptLevel) {
        Write-Host -NoNewline -ForegroundColor Green "$NestedPromptLevel-"
    }

    $h           = @(Get-History)
    $nextCommand = if ($h.Count -gt 0) { $h[-1].Id + 1 } else { 1 }
    Write-Host -NoNewline -ForegroundColor Red "${nextCommand}|"
    Write-Host -NoNewline -ForegroundColor Cyan "${drive}"
    Write-Host -NoNewline -ForegroundColor White ":${path}"

    if (Get-Command Write-VcsStatus -ErrorAction SilentlyContinue) {
        $realExit = $LASTEXITCODE
        Write-VcsStatus
        $global:LASTEXITCODE = $realExit
    }

    try {
        $txtRight  = "[$(Get-Date -Format 'HH:mm:ss')]`n"
        $startposx = $Host.UI.RawUI.WindowSize.Width - $txtRight.Length
        $startposy = $Host.UI.RawUI.CursorPosition.Y
        $Host.UI.RawUI.CursorPosition = New-Object System.Management.Automation.Host.Coordinates $startposx, $startposy
        $host.UI.RawUI.ForegroundColor = 'White'
        $Host.UI.Write($txtRight)
    } catch {
        Write-Host ''  # no cursor positioning available; just end the prompt line
    }

    return '>'
}

# oh-my-posh (Catppuccin Mocha, p10k-style). Replaces the prompt above when installed;
# the hand-rolled prompt stays as the fallback. Theme lives next to this profile.
$poshTheme = Join-Path $PSScriptRoot 'mocha.omp.json'
if ((Get-Command oh-my-posh -ErrorAction SilentlyContinue) -and (Test-Path $poshTheme)) {
    oh-my-posh init pwsh --config $poshTheme | Invoke-Expression
    if (Get-Command Enable-PoshTransientPrompt -ErrorAction SilentlyContinue) {
        Enable-PoshTransientPrompt
    }
    # Feeds the history-number segment (the old prompt's "N|" counter). omp's own
    # Set-PoshContext is a module stub; a global alias is the documented override.
    function global:Set-PoshHistoryId([bool]$originalStatus) {
        $h = @(Get-History -Count 1)
        $env:POSH_HIST_ID = if ($h.Count -gt 0) { $h[-1].Id + 1 } else { 1 }
    }
    New-Alias -Name 'Set-PoshContext' -Value 'Set-PoshHistoryId' -Scope Global -Force
}
Remove-Variable poshTheme -ErrorAction SilentlyContinue

# ---------------------------------------------------------------------------
# Helper functions
# ---------------------------------------------------------------------------
function Start-NewScope {
    param($Prompt = $null)
    Write-Host "Starting New Scope"
    if ($null -ne $Prompt) {
        if ($Prompt -is [ScriptBlock]) {
            $null = New-Item function:Prompt -Value $Prompt -Force
        } else {
            function Prompt { "$Prompt" }
        }
    }
    $host.EnterNestedPrompt()
}

function Restart { shutdown /r /t 1 }

function kraken {
    $curpath = (Get-Location).ProviderPath
    $logf    = "$env:TEMP\krakstart.log"
    $exe     = Get-Item "$env:LOCALAPPDATA\gitkraken\app-*\gitkraken.exe" -ErrorAction SilentlyContinue | Select-Object -Last 1
    if ($exe) {
        Start-Process -FilePath $exe -ArgumentList "--path $curpath" -RedirectStandardOutput $logf
    } else {
        Write-Warning "GitKraken not found"
    }
}

# ---------------------------------------------------------------------------
# Docker (native engine in WSL2 / Ubuntu) -- forward CLI from PowerShell
# ---------------------------------------------------------------------------
# `docker compose ...` rides along for free (compose is a docker subcommand).
function docker     { wsl.exe docker @args }
function lazydocker { wsl.exe lazydocker @args }
Set-Alias lzd lazydocker

# Tapestry CLI -- runs the NATIVE WSL/Ubuntu install, not the Windows fnm one.
# The engine is a Docker container on the WSL daemon and bind-mounts the project
# dir, so the CLI must run inside WSL with Linux (/mnt/...) paths. This forwards
# from PowerShell, mapping the current Windows dir to its /mnt path and pinning a
# clean PATH (fnm default node + system bins) so `node` and `docker` both resolve.
function tapestry {
    $nodeBin   = '/home/mallek/.local/share/fnm/aliases/default/bin'
    $cleanPath = "${nodeBin}:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
    $p         = $PWD.ProviderPath   # e.g. D:\Skunkworks\legends-forgotten
    $wslCwd    = '/mnt/' + $p.Substring(0,1).ToLower() + ($p.Substring(2) -replace '\\','/')
    wsl.exe --cd "$wslCwd" -e env "PATH=$cleanPath" tapestry @args
}

# ---------------------------------------------------------------------------
# This machine only: anything that does not belong in the shared profile
# ---------------------------------------------------------------------------
$localProfile = Join-Path (Split-Path -Parent $machineFile) 'profile.local.ps1'
if (Test-Path -LiteralPath $localProfile) {
    . $localProfile
}

# ---------------------------------------------------------------------------
# Cleanup
# ---------------------------------------------------------------------------
Remove-Variable vsPath -ErrorAction SilentlyContinue
Remove-Variable ProfileQuick -ErrorAction SilentlyContinue
Remove-Variable machineFile, localProfile, startupModules, mod, modPath -ErrorAction SilentlyContinue

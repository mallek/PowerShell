# OpEnv - run a command with secrets from one 1Password Environment.
#
# Each project gets a 1Password service account that can read exactly one Environment.
# Its token is stored DPAPI-encrypted, so the file only decrypts for this Windows user
# on this machine. A copied file is useless anywhere else.
#
# What this protects against: the token file leaving the machine (backup, sync, copy).
# What it does not: code already running as this user. That code can ask Windows to
# decrypt, exactly as this module does.

Set-StrictMode -Version Latest

function Get-OpEnvRoot {
    if ($env:OPENV_HOME) {
        return $env:OPENV_HOME
    }
    return (Join-Path $HOME '.secrets\op')
}

function Get-OpEnvPaths {
    param([Parameter(Mandatory = $true)][string]$Name)

    if ($Name -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$') {
        throw "Invalid name '$Name'. Use letters, digits, dot, dash, underscore."
    }
    $root = Get-OpEnvRoot
    return [pscustomobject]@{
        Root  = $root
        Token = (Join-Path $root "$Name.dpapi")
        Meta  = (Join-Path $root "$Name.json")
    }
}

function Save-OpToken {
    <#
    .SYNOPSIS
    Stores a 1Password service account token, DPAPI-encrypted, under a short name.
    .DESCRIPTION
    By default the token is typed or pasted at a hidden prompt, so it never lands in
    shell history or on disk in plaintext. -FromClipboard reads it from the clipboard
    and clears the clipboard. -FromFile reads a plaintext file and deletes it after.
    .EXAMPLE
    Save-OpToken -Name pickthree-errors -EnvironmentId abc123
    #>
    [CmdletBinding(DefaultParameterSetName = 'Prompt')]
    param(
        [Parameter(Mandatory = $true, Position = 0)][string]$Name,
        [Parameter(Mandatory = $true, Position = 1)][string]$EnvironmentId,
        [Parameter(ParameterSetName = 'Clipboard')][switch]$FromClipboard,
        [Parameter(ParameterSetName = 'File')][string]$FromFile,
        [Parameter(ParameterSetName = 'Secure')][securestring]$Token
    )

    $paths = Get-OpEnvPaths -Name $Name
    if ($EnvironmentId -notmatch '^[a-z0-9]{20,40}$') {
        throw "EnvironmentId '$EnvironmentId' does not look like a 1Password Environment id."
    }

    $plain = $null
    try {
        if ($PSCmdlet.ParameterSetName -eq 'Clipboard') {
            $plain = (Get-Clipboard -Raw)
            Set-Clipboard -Value ' '
        }
        elseif ($PSCmdlet.ParameterSetName -eq 'File') {
            $plain = (Get-Content -LiteralPath $FromFile -Raw)
        }
        elseif ($PSCmdlet.ParameterSetName -eq 'Secure') {
            $plain = (ConvertFrom-SecureString -SecureString $Token -AsPlainText)
        }
        else {
            $secure = Read-Host -Prompt "Paste the service account token for '$Name'" -AsSecureString
            $plain = (ConvertFrom-SecureString -SecureString $secure -AsPlainText)
        }

        if ($null -eq $plain) {
            throw 'No token given.'
        }
        $plain = $plain.Trim().TrimStart([char]0xFEFF)
        if ($plain -notmatch '^ops_[A-Za-z0-9_=-]{100,}$') {
            throw "That does not look like a 1Password service account token (expected 'ops_...')."
        }

        if (-not (Test-Path -LiteralPath $paths.Root)) {
            New-Item -ItemType Directory -Path $paths.Root -Force | Out-Null
        }
        $blob = ConvertFrom-SecureString -SecureString (ConvertTo-SecureString -String $plain -AsPlainText -Force)
        Set-Content -LiteralPath $paths.Token -Value $blob -Encoding ascii -NoNewline
        $meta = [ordered]@{
            name          = $Name
            environmentId = $EnvironmentId
            savedAt       = (Get-Date).ToString('yyyy-MM-ddTHH:mm:ssK')
            machine       = $env:COMPUTERNAME
            user          = $env:USERNAME
        }
        Set-Content -LiteralPath $paths.Meta -Value ($meta | ConvertTo-Json) -Encoding utf8

        if ($PSCmdlet.ParameterSetName -eq 'File') {
            Remove-Item -LiteralPath $FromFile -Force
        }
    }
    finally {
        $plain = $null
    }

    Write-Host "Saved token for '$Name' (Environment $EnvironmentId). Bound to $($env:USERNAME) on $($env:COMPUTERNAME)."
}

function Get-OpEnv {
    <#
    .SYNOPSIS
    Lists the stored names and the Environment each one opens. Shows no secrets.
    #>
    [CmdletBinding()]
    param()

    $root = Get-OpEnvRoot
    if (-not (Test-Path -LiteralPath $root)) {
        return
    }
    foreach ($f in (Get-ChildItem -LiteralPath $root -Filter '*.json' -File | Sort-Object Name)) {
        $m = Get-Content -LiteralPath $f.FullName -Raw | ConvertFrom-Json
        [pscustomobject]@{
            Name          = $m.name
            EnvironmentId = $m.environmentId
            SavedAt       = $m.savedAt
            HasToken      = (Test-Path -LiteralPath (Join-Path $root "$($m.name).dpapi"))
        }
    }
}

function Remove-OpToken {
    <#
    .SYNOPSIS
    Deletes a stored token and its metadata. Revoke the service account in 1Password too.
    #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    param([Parameter(Mandatory = $true, Position = 0)][string]$Name)

    $paths = Get-OpEnvPaths -Name $Name
    foreach ($p in @($paths.Token, $paths.Meta)) {
        if ((Test-Path -LiteralPath $p) -and $PSCmdlet.ShouldProcess($p, 'Remove')) {
            Remove-Item -LiteralPath $p -Force
        }
    }
}

function Invoke-OpEnv {
    <#
    .SYNOPSIS
    Runs a command with the secrets of one 1Password Environment in its environment.
    .DESCRIPTION
    Decrypts the stored token, hands it to 'op run --environment' for the length of
    the command, then removes it from this process again. Nothing is written to disk.
    .EXAMPLE
    openv pickthree-errors -- npm run report
    .EXAMPLE
    openv pogo-scanner -DryRun -- docker compose up -d
    .PARAMETER NoMasking
    Pass --no-masking to op run. Use it for interactive full-screen programs: masking
    makes op filter the program's output, which a terminal UI does not survive.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true, Position = 0)][string]$Name,
        [switch]$DryRun,
        [switch]$NoMasking,
        [Parameter(ValueFromRemainingArguments = $true)][string[]]$Command
    )

    $paths = Get-OpEnvPaths -Name $Name
    if (-not (Test-Path -LiteralPath $paths.Token) -or -not (Test-Path -LiteralPath $paths.Meta)) {
        throw "No stored token named '$Name'. Run Get-OpEnv to list them, Save-OpToken to add one."
    }
    $cmd = @($Command | Where-Object { $null -ne $_ })
    if ($cmd.Count -gt 0 -and $cmd[0] -eq '--') {
        $cmd = @($cmd | Select-Object -Skip 1)
    }
    if ($cmd.Count -eq 0) {
        throw 'No command given. Usage: openv <name> -- <command> [args]'
    }
    $meta = Get-Content -LiteralPath $paths.Meta -Raw | ConvertFrom-Json
    $opArgs = @('run', "--environment=$($meta.environmentId)")
    if ($NoMasking) {
        $opArgs += '--no-masking'
    }
    $opArgs = $opArgs + @('--') + $cmd

    if ($DryRun) {
        return ('op ' + ($opArgs -join ' '))
    }
    if (-not (Get-Command op -ErrorAction SilentlyContinue)) {
        throw "The 1Password CLI 'op' is not on PATH. Install it: winget install AgileBits.1Password.CLI"
    }

    $previous = $env:OP_SERVICE_ACCOUNT_TOKEN
    try {
        try {
            $secure = ConvertTo-SecureString -String (Get-Content -LiteralPath $paths.Token -Raw)
        }
        catch {
            throw "Could not decrypt the token for '$Name'. It was saved by another user or on another machine. Save it again here with Save-OpToken."
        }
        $env:OP_SERVICE_ACCOUNT_TOKEN = (ConvertFrom-SecureString -SecureString $secure -AsPlainText)
        & op @opArgs
    }
    finally {
        if ($null -eq $previous) {
            Remove-Item Env:OP_SERVICE_ACCOUNT_TOKEN -ErrorAction SilentlyContinue
        }
        else {
            $env:OP_SERVICE_ACCOUNT_TOKEN = $previous
        }
    }
}

Set-Alias -Name openv -Value Invoke-OpEnv

Export-ModuleMember -Function Save-OpToken, Get-OpEnv, Remove-OpToken, Invoke-OpEnv -Alias openv

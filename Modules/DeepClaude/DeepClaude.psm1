#
# DeepClaude PowerShell Module
# Launches Claude Code against DeepSeek's Anthropic-compatible endpoint.
# The API key lives outside this repo (default: ~/.secrets/deepseek-key.env).
#

function Read-DeepSeekKey {
    <#
    .SYNOPSIS
        Read a DeepSeek API key from a bare-key file, a NAME=key file, or an
        Export-Clixml (DPAPI-encrypted SecureString) file.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path)) {
        throw "No DeepSeek key file at $Path"
    }

    $raw = (Get-Content -LiteralPath $Path -Raw).Trim()

    # Export-Clixml output (DPAPI-encrypted SecureString or PSCredential).
    if ($raw.StartsWith('<Objs')) {
        $stored = Import-Clixml -LiteralPath $Path
        if ($stored -is [System.Management.Automation.PSCredential]) {
            $stored = $stored.Password
        }
        if ($stored -is [securestring]) {
            $stored = [System.Net.NetworkCredential]::new('', $stored).Password
        }
        $decoded = "$stored".Trim()
        if ([string]::IsNullOrWhiteSpace($decoded)) {
            throw "DeepSeek key file at $Path decoded to an empty value."
        }
        return $decoded
    }

    if ($raw -match '^\s*(?:export\s+)?[A-Za-z_][A-Za-z0-9_]*\s*=\s*(.+)$') {
        $raw = $Matches[1].Trim()
    }

    $key = $raw.Trim('"', "'")
    if ([string]::IsNullOrWhiteSpace($key)) {
        throw "DeepSeek key file at $Path is empty or unparseable."
    }

    return $key
}

function Start-DeepClaude {
    <#
    .SYNOPSIS
        Run Claude Code against DeepSeek for this session only.
    .DESCRIPTION
        Reads the API key from a file outside the repo, sets the Anthropic-compatible
        environment variables, runs claude, then removes every variable it set so a
        plain `claude` afterwards still hits Anthropic. Extra arguments pass through
        to claude.
    .PARAMETER KeyFile
        Path to the key file. Defaults to ~/.secrets/deepseek-key.env.
    .PARAMETER Model
        Primary model (also used for the Opus and Sonnet tiers).
    .PARAMETER FastModel
        Model for the Haiku tier and subagents.
    .PARAMETER ConfigDir
        CLAUDE_CONFIG_DIR for the session. Defaults to ~/.claude-deepseek so a
        DeepSeek session shares nothing with your normal ~/.claude (settings,
        memory, rules, skills, history) and nothing it saves can leak back. First
        run shows the usual onboarding there.
    .PARAMETER NoIsolation
        Use your normal config dir instead. DeepSeek then sees your rules and memory,
        and /model "set as default" can write to your shared settings.json.
    .PARAMETER DryRun
        Print the variables (key masked) and the command, run nothing.
    .PARAMETER ClaudeArgs
        Passed through to claude.
    #>
    [CmdletBinding(PositionalBinding = $false)]
    param(
        [string]$KeyFile = (Join-Path $HOME '.secrets\deepseek-key.env'),
        [string]$Model = 'deepseek-v4-pro',
        [string]$FastModel = 'deepseek-flash',
        [string]$ConfigDir = (Join-Path $HOME '.claude-deepseek'),
        [switch]$NoIsolation,
        [switch]$DryRun,
        [Parameter(ValueFromRemainingArguments)]
        [string[]]$ClaudeArgs
    )

    $key = Read-DeepSeekKey -Path $KeyFile

    $vars = [ordered]@{
        ANTHROPIC_BASE_URL             = 'https://api.deepseek.com/anthropic'
        ANTHROPIC_AUTH_TOKEN           = $key
        ANTHROPIC_MODEL                = $Model
        ANTHROPIC_DEFAULT_OPUS_MODEL   = $Model
        ANTHROPIC_DEFAULT_SONNET_MODEL = $Model
        ANTHROPIC_DEFAULT_HAIKU_MODEL  = $FastModel
        CLAUDE_CODE_SUBAGENT_MODEL     = $FastModel
    }
    if (-not $NoIsolation) {
        $vars['CLAUDE_CONFIG_DIR'] = $ConfigDir
    }

    if ($DryRun) {
        $lines = foreach ($name in $vars.Keys) {
            $value = $vars[$name]
            if ($name -eq 'ANTHROPIC_AUTH_TOKEN') {
                $value = '***'
            }
            "$name=$value"
        }
        return (($lines + "claude $($ClaudeArgs -join ' ')") -join "`n")
    }

    # Remember anything we are about to overwrite so it can be restored.
    $previous = @{}
    foreach ($name in $vars.Keys) {
        $previous[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
    }

    try {
        foreach ($name in $vars.Keys) {
            [Environment]::SetEnvironmentVariable($name, $vars[$name], 'Process')
        }
        & claude @ClaudeArgs
    }
    finally {
        foreach ($name in $vars.Keys) {
            [Environment]::SetEnvironmentVariable($name, $previous[$name], 'Process')
        }
        $key = $null
        $vars = $null
    }
}

Set-Alias -Name deepclaude -Value Start-DeepClaude

Export-ModuleMember -Function Start-DeepClaude -Alias deepclaude

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $here 'DeepClaude.psd1') -Force

Describe 'Start-DeepClaude' {
    BeforeEach {
        $script:kf = Join-Path $TestDrive 'key.env'
    }

    It 'accepts a bare key' {
        Set-Content -LiteralPath $script:kf -Value 'sk-bare'
        $out = Start-DeepClaude -KeyFile $script:kf -DryRun
        $out | Should -Match 'ANTHROPIC_BASE_URL=https://api\.deepseek\.com/anthropic'
    }

    It 'accepts NAME=key and quoted forms' {
        Set-Content -LiteralPath $script:kf -Value 'DEEPSEEK_API_KEY="sk-quoted"'
        { Start-DeepClaude -KeyFile $script:kf -DryRun } | Should -Not -Throw
    }

    It 'never prints the key in a dry run' {
        Set-Content -LiteralPath $script:kf -Value 'sk-secret-value'
        $out = Start-DeepClaude -KeyFile $script:kf -DryRun
        $out | Should -Not -Match 'sk-secret-value'
        $out | Should -Match 'ANTHROPIC_AUTH_TOKEN=\*\*\*'
    }

    It 'accepts an Export-Clixml SecureString file' {
        ConvertTo-SecureString 'sk-clixml-secret' -AsPlainText -Force | Export-Clixml -LiteralPath $script:kf
        $out = Start-DeepClaude -KeyFile $script:kf -DryRun
        $out | Should -Match 'ANTHROPIC_AUTH_TOKEN=\*\*\*'
        $out | Should -Not -Match 'sk-clixml-secret'
    }

    It 'returns the decoded key as a single line from a Clixml file' {
        ConvertTo-SecureString 'sk-clixml-secret' -AsPlainText -Force | Export-Clixml -LiteralPath $script:kf
        $key = & (Get-Module DeepClaude) { param($p) Read-DeepSeekKey -Path $p } $script:kf
        $key | Should -Be 'sk-clixml-secret'
        $key | Should -Not -Match '[
]'
    }

    It 'throws when the key file is missing' {
        { Start-DeepClaude -KeyFile (Join-Path $TestDrive 'nope.env') -DryRun } | Should -Throw
    }

    It 'throws when the key file is empty' {
        Set-Content -LiteralPath $script:kf -Value ''
        { Start-DeepClaude -KeyFile $script:kf -DryRun } | Should -Throw
    }

    It 'isolates the config dir by default' {
        Set-Content -LiteralPath $script:kf -Value 'sk-x'
        $expected = [regex]::Escape((Join-Path $HOME '.claude-deepseek'))
        (Start-DeepClaude -KeyFile $script:kf -DryRun) | Should -Match "CLAUDE_CONFIG_DIR=$expected"
    }

    It 'honors -ConfigDir' {
        Set-Content -LiteralPath $script:kf -Value 'sk-x'
        (Start-DeepClaude -KeyFile $script:kf -ConfigDir 'C:\iso' -DryRun) | Should -Match ('CLAUDE_CONFIG_DIR=' + [regex]::Escape('C:\iso'))
    }

    It 'omits CLAUDE_CONFIG_DIR with -NoIsolation' {
        Set-Content -LiteralPath $script:kf -Value 'sk-x'
        (Start-DeepClaude -KeyFile $script:kf -NoIsolation -DryRun) | Should -Not -Match 'CLAUDE_CONFIG_DIR'
    }

    It 'passes extra arguments through to claude' {
        Set-Content -LiteralPath $script:kf -Value 'sk-x'
        (Start-DeepClaude -KeyFile $script:kf -DryRun -ClaudeArgs '--continue') | Should -Match 'claude --continue'
    }

    It 'does not bind bare arguments to a named parameter' {
        Set-Content -LiteralPath $script:kf -Value 'sk-x'
        $out = Start-DeepClaude -KeyFile $script:kf -DryRun --continue
        $out | Should -Match 'claude --continue'
    }
}

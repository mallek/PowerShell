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

    Context 'key from a 1Password Environment' {
        BeforeEach {
            $script:oldOpHome = $env:OPENV_HOME
            $env:OPENV_HOME = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            Import-Module OpEnv -Force
            # Not a real token. Right shape only.
            $fake = ConvertTo-SecureString -String ('ops_' + ('Ab3_-' * 24)) -AsPlainText -Force
            Save-OpToken -Name deepclaude -EnvironmentId 'abcdefghij0123456789abcdef' -Token $fake 6>$null
        }

        AfterEach {
            $env:OPENV_HOME = $script:oldOpHome
        }

        It 'launches through openv and keeps the key out of this session' {
            $out = Start-DeepClaude -DryRun --continue
            $out | Should -Match "ANTHROPIC_AUTH_TOKEN=\(from 1Password Environment 'deepclaude'\)"
            $out | Should -Match 'openv deepclaude -NoMasking -- claude --continue'
            $out | Should -Not -Match 'ops_'
        }

        It 'prefers an explicit key file over the Environment' {
            Set-Content -LiteralPath $script:kf -Value 'sk-fromfile'
            $out = Start-DeepClaude -KeyFile $script:kf -DryRun
            $out | Should -Match 'ANTHROPIC_AUTH_TOKEN=\*\*\*'
            $out | Should -Not -Match 'openv'
        }

        # Skipped on a machine that still has the old key file, so the test never reads a real key.
        It 'falls back to the key file when no token is stored for that name' -Skip:(Test-Path (Join-Path $HOME '.secrets\deepseek-key.env')) {
            { Start-DeepClaude -OpEnvName nothere -DryRun } | Should -Throw '*No DeepSeek key file*'
        }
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

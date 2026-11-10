$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $here 'OpEnv.psd1') -Force

Describe 'OpEnv' {
    BeforeEach {
        $script:oldHome = $env:OPENV_HOME
        # TestDrive is shared by every test in the block, so each test gets its own folder.
        $env:OPENV_HOME = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        # Not a real token. Right shape only: ops_ plus 120 url-safe characters.
        $script:fake = 'ops_' + ('Ab3_-' * 24)
        $script:secure = ConvertTo-SecureString -String $script:fake -AsPlainText -Force
        $script:envId = 'abcdefghij0123456789abcdef'
    }

    AfterEach {
        $env:OPENV_HOME = $script:oldHome
    }

    It 'stores the token encrypted, never in plaintext' {
        Save-OpToken -Name demo -EnvironmentId $script:envId -Token $script:secure 6>$null
        $blob = Get-Content -LiteralPath (Join-Path $env:OPENV_HOME 'demo.dpapi') -Raw
        $blob | Should -Not -BeNullOrEmpty
        $blob | Should -Not -Match 'ops_'
        $blob | Should -Not -Match ([regex]::Escape('Ab3_-Ab3_-'))
    }

    It 'round-trips the token for the same user' {
        Save-OpToken -Name demo -EnvironmentId $script:envId -Token $script:secure 6>$null
        $blob = Get-Content -LiteralPath (Join-Path $env:OPENV_HOME 'demo.dpapi') -Raw
        $back = ConvertFrom-SecureString -SecureString (ConvertTo-SecureString -String $blob) -AsPlainText
        $back | Should -BeExactly $script:fake
    }

    It 'rejects something that is not a service account token' {
        $bad = ConvertTo-SecureString -String 'hunter2' -AsPlainText -Force
        { Save-OpToken -Name demo -EnvironmentId $script:envId -Token $bad } | Should -Throw '*service account token*'
        Test-Path (Join-Path $env:OPENV_HOME 'demo.dpapi') | Should -BeFalse
    }

    It 'rejects a bad name and a bad environment id' {
        { Save-OpToken -Name '..\escape' -EnvironmentId $script:envId -Token $script:secure } | Should -Throw '*Invalid name*'
        { Save-OpToken -Name demo -EnvironmentId 'NOPE' -Token $script:secure } | Should -Throw '*Environment id*'
    }

    It 'reads a plaintext file and deletes it' {
        $src = Join-Path $TestDrive 'plain.token'
        Set-Content -LiteralPath $src -Value $script:fake
        Save-OpToken -Name fromfile -EnvironmentId $script:envId -FromFile $src 6>$null
        Test-Path $src | Should -BeFalse
        Test-Path (Join-Path $env:OPENV_HOME 'fromfile.dpapi') | Should -BeTrue
    }

    It 'lists names and environment ids without secrets' {
        Save-OpToken -Name alpha -EnvironmentId $script:envId -Token $script:secure 6>$null
        Save-OpToken -Name beta -EnvironmentId $script:envId -Token $script:secure 6>$null
        $list = @(Get-OpEnv)
        $list.Count | Should -Be 2
        $list[0].Name | Should -Be 'alpha'
        $list[0].EnvironmentId | Should -Be $script:envId
        $list[0].HasToken | Should -BeTrue
        ($list | Out-String) | Should -Not -Match 'ops_'
    }

    It 'builds the op run command in dry run, without the token' {
        Save-OpToken -Name demo -EnvironmentId $script:envId -Token $script:secure 6>$null
        $out = Invoke-OpEnv demo -DryRun -- node app.js --port 4000
        $out | Should -BeExactly "op run --environment=$($script:envId) -- node app.js --port 4000"
        $out | Should -Not -Match 'ops_'
    }

    It 'adds --no-masking when asked, and accepts the command as an array' {
        Save-OpToken -Name demo -EnvironmentId $script:envId -Token $script:secure 6>$null
        $out = Invoke-OpEnv -Name demo -DryRun -NoMasking -Command @('claude', '-p', 'hi')
        $out | Should -BeExactly "op run --environment=$($script:envId) --no-masking -- claude -p hi"
    }

    It 'fails clearly for an unknown name or a missing command' {
        { Invoke-OpEnv nothere -DryRun -- node app.js } | Should -Throw '*No stored token*'
        Save-OpToken -Name demo -EnvironmentId $script:envId -Token $script:secure 6>$null
        { Invoke-OpEnv demo -DryRun } | Should -Throw '*No command given*'
    }

    It 'leaves OP_SERVICE_ACCOUNT_TOKEN untouched in dry run' {
        Save-OpToken -Name demo -EnvironmentId $script:envId -Token $script:secure 6>$null
        $before = $env:OP_SERVICE_ACCOUNT_TOKEN
        Invoke-OpEnv demo -DryRun -- node app.js | Out-Null
        $env:OP_SERVICE_ACCOUNT_TOKEN | Should -Be $before
    }

    It 'removes a stored token' {
        Save-OpToken -Name demo -EnvironmentId $script:envId -Token $script:secure 6>$null
        Remove-OpToken -Name demo
        @(Get-OpEnv).Count | Should -Be 0
        Test-Path (Join-Path $env:OPENV_HOME 'demo.dpapi') | Should -BeFalse
    }
}

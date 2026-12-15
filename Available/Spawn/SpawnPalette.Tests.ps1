BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'Spawn.psd1') -Force
    $script:savedRoot = InModuleScope Spawn { $script:AssistantRoot }
    # The machine running the tests may have preferPsmux on. Every test starts with it off.
    $script:savedPreferPsmux = InModuleScope Spawn { $script:PreferPsmux }
    function Set-PreferPsmux([bool]$On) {
        InModuleScope Spawn -Parameters @{ On = $On } { $script:PreferPsmux = $On }
    }
    Set-PreferPsmux $false

    function Set-Root([string]$Path) {
        InModuleScope Spawn -Parameters @{ Path = $Path } { $script:AssistantRoot = $Path }
    }
    function New-Kickoff([string]$Folder, [string]$Name, [string[]]$Body, [int]$MinutesOld = 0) {
        $dir = Join-Path $script:root "state\$Folder"
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $path = Join-Path $dir "$Name.md"
        Set-Content -LiteralPath $path -Value $Body
        (Get-Item -LiteralPath $path).LastWriteTime = (Get-Date).AddMinutes(-$MinutesOld)
        return $path
    }
    function Get-Palette {
        return (Get-AgentKickoffPalette | ConvertFrom-Json)
    }
}
AfterAll {
    Set-Root $script:savedRoot
    Set-PreferPsmux $script:savedPreferPsmux
}

Describe 'Get-AgentKickoffPalette' {
    BeforeEach {
        $script:root = Join-Path $TestDrive ([guid]::NewGuid())
        New-Item -ItemType Directory -Path $script:root | Out-Null
        Set-Root $script:root
    }
    It 'lists handoffs before spawns, newest first' {
        New-Kickoff 'spawns' 'old' '# Old' 300 | Out-Null
        New-Kickoff 'spawns' 'new' '# New' 5 | Out-Null
        New-Kickoff 'handoffs' 'topic--plan' '# Topic' 900 | Out-Null
        $p = Get-Palette
        $p.items.title | Should -Be @('Topic', 'New', 'Old')
        $p.items.section | Should -Be @('Handoffs', 'Spawns', 'Spawns')
        $p.subtitle | Should -Be '2 spawns, 1 handoffs'
        $p.items[1].subtitle | Should -Be 'new, 5m ago'
        $p.items[2].subtitle | Should -Be 'old, 5h ago'
    }
    It 'tags the model, the effort, and an unattended kickoff' {
        New-Kickoff 'spawns' 'go' @('# Go', '- **Target model:** sonnet', '- **Effort:** high', '- **Mode:** unattended') | Out-Null
        (Get-Palette).items[0].tags.text | Should -Be @('sonnet', 'high', 'unattended')
    }
    It 'does not tag an attended one' {
        New-Kickoff 'spawns' 'sit' @('# Sit', '- **Mode:** attended') | Out-Null
        (Get-Palette).items[0].tags.text | Should -Be 'opus'
    }
    It 'quotes a path so the run line parses back to exactly that path: <Name>' -TestCases @(
        @{ Name = "it's" }, @{ Name = 'a $HOME b' }, @{ Name = "curly$([char]0x2019)quote" }
    ) {
        $path = New-Kickoff 'spawns' $Name '# Q'
        $run = (Get-Palette).items[0].run
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($run, [ref]$null, [ref]$errors)
        $errors | Should -BeNullOrEmpty
        $call = $ast.EndBlock.Statements[0].PipelineElements[0]
        $call.CommandElements.Count | Should -Be 3
        $call.CommandElements[2].Value | Should -Be $path
    }
    It 'names the wt window in the details, and the psmux session when preferPsmux is on' {
        New-Kickoff 'spawns' 'where' '# Where' | Out-Null
        (Get-Palette).items[0].details | Should -Match '\*\*Window:\*\* agent-relay'
        Set-PreferPsmux $true
        try {
            $details = (Get-Palette).items[0].details
        } finally {
            Set-PreferPsmux $false
        }
        $details | Should -Match '\*\*Window:\*\* psmux session marvin while it runs, else agent-relay'
        (Get-Palette).items[0].run | Should -Not -Match 'Backend'
    }
    It 'watches the kickoff folders that exist' {
        New-Kickoff 'spawns' 'x' '# X' | Out-Null
        (Get-Palette).watch | Should -Be (Join-Path $script:root 'state\spawns')
    }
    It 'says so when there are no kickoffs' {
        $p = Get-Palette
        @($p.items).Count | Should -Be 1
        $p.items[0].title | Should -Match 'No kickoff'
        $p.items[0].run | Should -BeNullOrEmpty
    }
}

Describe 'Start-AgentSession quoting' {
    BeforeEach {
        $script:root = Join-Path $TestDrive ([guid]::NewGuid())
        New-Item -ItemType Directory -Path $script:root | Out-Null
        Set-Root $script:root
        Mock -ModuleName Spawn Test-AgentWorkDirTrust { $true }
        function Get-ClaudeCall([string]$Line) {
            $child = $Line.Substring($Line.IndexOf('-Command "') + 10).TrimEnd('"')
            $errors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseInput($child, [ref]$null, [ref]$errors)
            $errors | Should -BeNullOrEmpty
            $last = $ast.EndBlock.Statements[-1].PipelineElements[0]
            $last.GetCommandName() | Should -Be 'claude'
            return $last
        }
    }
    It 'hands claude the whole prompt as one argument for a file named <Name>' -TestCases @(
        @{ Name = "it's" }, @{ Name = "x'; Write-Host PWNED; '" }, @{ Name = "curly$([char]0x2019)quote" }
    ) {
        $path = New-Kickoff 'spawns' $Name '# Q'
        $call = Get-ClaudeCall (Start-AgentSession -HandoffFile $path -WorkDir $script:root -DryRun)
        $call.CommandElements[-1].Value | Should -Be "Read $path and do what it says."
    }
    It 'quotes a settings path with an apostrophe' {
        $path = New-Kickoff 'spawns' 'plain' '# Q'
        $settings = Join-Path $script:root "it's.json"
        Set-Content -LiteralPath $settings '{}'
        $call = Get-ClaudeCall (Start-AgentSession -HandoffFile $path -WorkDir $script:root -Settings $settings -DryRun)
        $call.CommandElements.Value | Should -Contain $settings
    }
}

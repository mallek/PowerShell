$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $here '..\Spawn\Spawn.psd1') -Force
Import-Module (Join-Path $here 'Marvin.psd1') -Force

Describe 'Start-MarvinSession -Psmux' {
    It 'includes Start-Dispatcher in the window-0 command by default' {
        Start-MarvinSession -Psmux -DryRun | Should -Match 'Start-Dispatcher'
    }
    It 'omits Start-Dispatcher with -NoDispatch' {
        Start-MarvinSession -Psmux -NoDispatch -DryRun | Should -Not -Match 'Start-Dispatcher'
    }
    It 'never includes Start-Dispatcher on the plain wt path' {
        Start-MarvinSession -DryRun | Should -Not -Match 'Start-Dispatcher'
    }
    It 'announces the dispatch window and logs a launch failure to log.md' {
        $out = Start-MarvinSession -Psmux -DryRun
        $out | Should -Match ([regex]::Escape("Write-Host 'dispatch window started'"))
        $out | Should -Match ([regex]::Escape("Add-Content -LiteralPath 'C:\Users\travishaley\marvin\state\dispatcher\log.md'"))
        $out | Should -Match 'dispatcher launch failed'
    }
}

Describe 'Start-MarvinSession NODISPATCH marker' {
    BeforeEach {
        $script:mhome = Join-Path $TestDrive ([guid]::NewGuid())
        New-Item -ItemType Directory $script:mhome | Out-Null
        $script:marker = Join-Path $script:mhome 'state\dispatcher\NODISPATCH'
    }

    It 'writes the marker with -NoDispatch' {
        InModuleScope Marvin -Parameters @{ MHome = $script:mhome } {
            param($MHome)
            $script:MarvinHome = $MHome
            Mock wt.exe {}
            Start-MarvinSession -Psmux -NoDispatch
            Should -Invoke wt.exe -Times 1 -Exactly
        }
        Test-Path -LiteralPath $script:marker | Should -BeTrue
    }
    It 'removes the marker on a default -Psmux launch' {
        New-Item -ItemType Directory (Split-Path -Parent $script:marker) -Force | Out-Null
        New-Item -ItemType File $script:marker | Out-Null
        InModuleScope Marvin -Parameters @{ MHome = $script:mhome } {
            param($MHome)
            $script:MarvinHome = $MHome
            Mock wt.exe {}
            Start-MarvinSession -Psmux
            Should -Invoke wt.exe -Times 1 -Exactly
        }
        Test-Path -LiteralPath $script:marker | Should -BeFalse
    }
    It 'writes no marker on a dry run' {
        InModuleScope Marvin -Parameters @{ MHome = $script:mhome } {
            param($MHome)
            $script:MarvinHome = $MHome
            Start-MarvinSession -Psmux -NoDispatch -DryRun | Out-Null
        }
        Test-Path -LiteralPath $script:marker | Should -BeFalse
    }
    AfterAll {
        InModuleScope Marvin {
            $script:MarvinHome = Join-Path $env:USERPROFILE 'marvin'
        }
    }
}

Describe 'Start-Dispatcher' {
    It 'builds a psmux window named dispatch with sonnet, medium, skip-permissions and the draft-only settings file' {
        $out = Start-Dispatcher -DryRun
        $out | Should -Match 'new-window -d -t marvin: -n dispatch'
        $out | Should -Match 'claude --model sonnet --effort medium'
        $out | Should -Match '--dangerously-skip-permissions'
        $out | Should -Match ([regex]::Escape("--settings 'C:\Users\travishaley\marvin\dispatch\settings-draft.json'"))
        $out | Should -Match ([regex]::Escape('marvin\dispatch\kickoff.md and do what it says.'))
    }
}

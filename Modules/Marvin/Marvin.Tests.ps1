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
}

Describe 'Start-Dispatcher' {
    It 'builds a psmux window named dispatch with sonnet, medium, skip-permissions and the settings file' {
        $out = Start-Dispatcher -DryRun
        $out | Should -Match 'new-window -d -t marvin: -n dispatch'
        $out | Should -Match 'claude --model sonnet --effort medium'
        $out | Should -Match '--dangerously-skip-permissions'
        $out | Should -Match ([regex]::Escape("--settings 'C:\Users\travishaley\marvin\dispatch\settings.json'"))
        $out | Should -Match ([regex]::Escape('marvin\dispatch\kickoff.md and do what it says.'))
    }
}

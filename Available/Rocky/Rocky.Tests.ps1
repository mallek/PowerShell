BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'Rocky.psd1') -Force
}
Describe 'Start-RockySession' {
    It 'starts plain claude in the rocky folder, in the current terminal window' {
        $line = Start-RockySession -DryRun
        $line | Should -Be "wt.exe -w 0 new-tab -d $(Join-Path $env:USERPROFILE 'rocky') --title rocky pwsh.exe -NoExit -Command claude"
    }
}

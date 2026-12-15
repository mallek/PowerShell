BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'AudioMode.psd1') -Force
}
Describe 'AudioMode' {
    BeforeEach {
        $script:dir = Join-Path $TestDrive ([guid]::NewGuid())
        New-Item -ItemType Directory -Path $script:dir | Out-Null
        $script:config = Join-Path $script:dir 'config.txt'
        Set-Content (Join-Path $script:dir 'sony-music.txt') 'x'
        InModuleScope AudioMode -Parameters @{ Dir = $script:dir } { $script:ConfigDirectory = $Dir }
    }
    It 'reads <Expected> from "<Text>"' -TestCases @(
        @{ Text = 'Include: sony-music.txt'; Expected = 'music' }
        @{ Text = 'Include: sony-surround.txt'; Expected = 'surround' }
        @{ Text = '# Equalizer APO bypassed'; Expected = 'off' }
    ) {
        Set-Content $script:config $Text
        Get-AudioMode | Should -Be $Expected
    }
    It 'is off when there is no config file' {
        Get-AudioMode | Should -Be 'off'
    }
    It 'writes the same file the old extension did' {
        Set-AudioMode music
        [System.IO.File]::ReadAllText($script:config) | Should -Be "Include: sony-music.txt`r`n"
        Set-AudioMode off
        [System.IO.File]::ReadAllText($script:config) | Should -Be "# Equalizer APO bypassed`r`n"
    }
    It 'refuses a mode whose profile is missing and leaves the config alone' {
        Set-AudioMode music
        { Set-AudioMode surround } | Should -Throw '*sony-surround.txt*'
        Get-AudioMode | Should -Be 'music'
    }
    It 'lists the three modes, marks the current one, and watches the file' {
        Set-AudioMode music
        $p = Get-AudioModePalette | ConvertFrom-Json
        $p.subtitle | Should -Be 'now: music'
        $p.items.title | Should -Be @('music', 'surround', 'off')
        $p.items[0].tags.text | Should -Be 'current'
        $p.items[1].tags | Should -BeNullOrEmpty
        $p.items[0].run | Should -Be 'Set-AudioMode music'
        $p.watch | Should -Be $script:config
    }
}

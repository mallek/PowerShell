$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $here 'Dispatch.psd1') -Force

Describe 'Dispatch ledger' {
    BeforeEach { $script:root = Join-Path $TestDrive ([guid]::NewGuid()); New-Item -ItemType Directory $script:root | Out-Null }

    It 'reports unseen key as not seen' { Test-DispatchSeen -Key 'VV-1:triage' -Root $script:root | Should -BeFalse }
    It 'reports a key as seen after Add-DispatchLedgerEntry' {
        Add-DispatchLedgerEntry -Key 'VV-1:triage' -Kind jira-triage -Action spawned -Root $script:root | Out-Null
        Test-DispatchSeen -Key 'VV-1:triage' -Root $script:root | Should -BeTrue
    }
    It 'skips a malformed trailing line with a warning' {
        Add-DispatchLedgerEntry -Key 'a' -Kind jira-triage -Action spawned -Root $script:root | Out-Null
        Add-Content -LiteralPath (Get-DispatchPaths -Root $script:root).Ledger -Value '{"ts":"2026-10-29T0'
        Test-DispatchSeen -Key 'a' -Root $script:root -WarningVariable w -WarningAction SilentlyContinue | Should -BeTrue
        $w | Should -Not -BeNullOrEmpty
    }
    It 'Initialize throws on a populated ledger without -Force and seeds with it' {
        Add-DispatchLedgerEntry -Key 'a' -Kind jira-triage -Action spawned -Root $script:root | Out-Null
        { Initialize-DispatchLedger -Keys 'b' -Kind jira-triage -Root $script:root } | Should -Throw '*-Force*'
        Initialize-DispatchLedger -Keys 'a','b' -Kind jira-triage -Root $script:root -Force | Should -Be 1
    }
}

Describe 'Dispatch budget' {
    BeforeEach { $script:root = Join-Path $TestDrive ([guid]::NewGuid()); New-Item -ItemType Directory $script:root | Out-Null }

    It 'counts spawned entries on the Mountain date, not UTC' {
        $p = (Get-DispatchPaths -Root $script:root).Ledger
        Add-Content $p '{"ts":"2026-10-30T05:50:00.0000000Z","key":"a","kind":"jira-triage","action":"spawned"}'
        Add-Content $p '{"ts":"2026-10-30T06:10:00.0000000Z","key":"b","kind":"jira-triage","action":"spawned"}'
        $late = [datetime]::Parse('2026-10-30T05:55:00Z').ToUniversalTime()
        (Get-DispatchBudget -Now $late -Root $script:root).DayRemaining | Should -Be 9
        $next = [datetime]::Parse('2026-10-30T06:15:00Z').ToUniversalTime()
        (Get-DispatchBudget -Now $next -Root $script:root).DayRemaining | Should -Be 9
    }
    It 'ignores seeded and dry-run entries' {
        Add-DispatchLedgerEntry -Key 'a' -Kind jira-triage -Action seeded -Root $script:root | Out-Null
        Add-DispatchLedgerEntry -Key 'b' -Kind jira-triage -Action dry-run -Root $script:root | Out-Null
        (Get-DispatchBudget -Root $script:root).DayRemaining | Should -Be 10
    }
    It 'subtracts SpawnedThisCycle from the per-cycle cap' {
        (Get-DispatchBudget -SpawnedThisCycle 1 -Root $script:root).CycleRemaining | Should -Be 1
    }
    It 'applies a budget override dated today (Mountain) and reports it' {
        $now = [datetime]::Parse('2026-10-30T18:00:00Z').ToUniversalTime()
        Set-Content -LiteralPath (Join-Path $script:root 'budget-override.json') -Value '{"date":"2026-10-30","perDay":16,"reason":"backlog"}'
        $b = Get-DispatchBudget -Now $now -Root $script:root
        $b.DayRemaining | Should -Be 16
        $b.PerDay | Should -Be 16
        $b.Overridden | Should -BeTrue
    }
    It 'uses the Mountain date for the override, not UTC' {
        Set-Content -LiteralPath (Join-Path $script:root 'budget-override.json') -Value '{"date":"2026-10-29","perDay":16}'
        $lateMountain = [datetime]::Parse('2026-10-30T05:55:00Z').ToUniversalTime()
        (Get-DispatchBudget -Now $lateMountain -Root $script:root).DayRemaining | Should -Be 16
        $nextMountain = [datetime]::Parse('2026-10-30T06:15:00Z').ToUniversalTime()
        (Get-DispatchBudget -Now $nextMountain -Root $script:root).DayRemaining | Should -Be 10
    }
    It 'ignores an override dated another day' {
        $now = [datetime]::Parse('2026-10-31T18:00:00Z').ToUniversalTime()
        Set-Content -LiteralPath (Join-Path $script:root 'budget-override.json') -Value '{"date":"2026-10-30","perDay":16}'
        $b = Get-DispatchBudget -Now $now -Root $script:root
        $b.DayRemaining | Should -Be 10
        $b.Overridden | Should -BeFalse
    }
    It 'lets an explicit -PerDay win over the override' {
        $now = [datetime]::Parse('2026-10-30T18:00:00Z').ToUniversalTime()
        Set-Content -LiteralPath (Join-Path $script:root 'budget-override.json') -Value '{"date":"2026-10-30","perDay":16}'
        (Get-DispatchBudget -PerDay 4 -Now $now -Root $script:root).DayRemaining | Should -Be 4
    }
    It 'ignores a malformed or unusable override with a warning' {
        $now = [datetime]::Parse('2026-10-30T18:00:00Z').ToUniversalTime()
        $p = Join-Path $script:root 'budget-override.json'
        Set-Content -LiteralPath $p -Value '{"date":"2026-10-3'
        (Get-DispatchBudget -Now $now -Root $script:root -WarningVariable w1 -WarningAction SilentlyContinue).DayRemaining | Should -Be 10
        $w1 | Should -Not -BeNullOrEmpty
        Set-Content -LiteralPath $p -Value '{"date":"2026-10-30","perDay":"lots"}'
        (Get-DispatchBudget -Now $now -Root $script:root -WarningVariable w2 -WarningAction SilentlyContinue).DayRemaining | Should -Be 10
        $w2 | Should -Not -BeNullOrEmpty
    }
}

Describe 'Dispatch slugs, pause, inbox, status' {
    BeforeEach { $script:root = Join-Path $TestDrive ([guid]::NewGuid()); New-Item -ItemType Directory $script:root | Out-Null }

    It 'derives deterministic slugs' {
        New-DispatchSlug -Kind jira-triage -Key 'VV-2207:triage' | Should -Be 'vv-2207-triage'
        New-DispatchSlug -Kind slack-review -Key 'pr:Atlas-InventoryService#768' | Should -Be 'pr-atlas-inventoryservice-768-review'
        New-DispatchSlug -Kind slack-new-work -Key 'C02CJAW849K:1761234567.123456' | Should -Be 'new-work-1761234567-123456'
    }
    It 'detects PAUSE' {
        Test-DispatchPaused -Root $script:root | Should -BeFalse
        New-Item -ItemType File (Get-DispatchPaths -Root $script:root).Pause | Out-Null
        Test-DispatchPaused -Root $script:root | Should -BeTrue
    }
    It 'lists pending inbox items and completes them' {
        $inbox = (Get-DispatchPaths -Root $script:root).Inbox
        New-Item -ItemType Directory $inbox -Force | Out-Null
        Set-Content (Join-Path $inbox 'x.md') "---`nkind: slack-reply`nslug: x`ntarget: C02CJAW849K/1.2`ncreated: 2026-10-29T10:00:00Z`n---`nhello"
        $items = Get-DispatchInbox -Root $script:root
        $items.Count | Should -Be 1
        $items[0].Target | Should -Be 'C02CJAW849K/1.2'
        Complete-DispatchInbox -Name 'x.md' -Root $script:root
        (Get-DispatchInbox -Root $script:root).Count | Should -Be 0
        Test-Path (Join-Path (Get-DispatchPaths -Root $script:root).InboxDone 'x.md') | Should -BeTrue
    }
    It 'reports minutes since the last cycle ok heartbeat' {
        $stamp = [DateTimeOffset]::Now.AddMinutes(-45).ToString('yyyy-MM-dd HH:mm zzz', [cultureinfo]::InvariantCulture)
        Add-Content -LiteralPath (Get-DispatchPaths -Root $script:root).Log -Value "- $stamp cycle ok: 3 candidates, 0 spawned, 0 deferred"
        $s = Get-DispatchStatus -Root $script:root
        $s.MinutesSinceCycle | Should -BeGreaterOrEqual 44
        $s.LastCycleUtc | Should -Not -BeNullOrEmpty
        $s.Paused | Should -BeFalse
    }
    It 'ignores a newer dry-run line and the ledger when measuring the last cycle' {
        $log = (Get-DispatchPaths -Root $script:root).Log
        $old = [DateTimeOffset]::Now.AddMinutes(-90).ToString('yyyy-MM-dd HH:mm zzz', [cultureinfo]::InvariantCulture)
        $new = [DateTimeOffset]::Now.AddMinutes(-5).ToString('yyyy-MM-dd HH:mm zzz', [cultureinfo]::InvariantCulture)
        Add-Content -LiteralPath $log -Value "- $old cycle ok: 1 candidates, 0 spawned, 0 deferred"
        Add-Content -LiteralPath $log -Value "- $new dry-run ok: 1 candidates, 0 would-spawn, 0 deferred"
        Add-DispatchLedgerEntry -Key 'a' -Kind jira-triage -Action spawned -Root $script:root | Out-Null
        $s = Get-DispatchStatus -Root $script:root
        $s.MinutesSinceCycle | Should -BeGreaterOrEqual 89
    }
    It 'counts cycle degraded and cycle paused lines as heartbeats' {
        $log = (Get-DispatchPaths -Root $script:root).Log
        $a = [DateTimeOffset]::Now.AddMinutes(-60).ToString('yyyy-MM-dd HH:mm zzz', [cultureinfo]::InvariantCulture)
        $b = [DateTimeOffset]::Now.AddMinutes(-20).ToString('yyyy-MM-dd HH:mm zzz', [cultureinfo]::InvariantCulture)
        Add-Content -LiteralPath $log -Value "- $a cycle paused"
        Add-Content -LiteralPath $log -Value "- $b cycle degraded: review; 2 candidates, 0 spawned, 0 deferred"
        $s = Get-DispatchStatus -Root $script:root
        $s.MinutesSinceCycle | Should -BeGreaterOrEqual 19
        $s.MinutesSinceCycle | Should -BeLessThan 30
    }
    It 'counts a cycle quiet line as a heartbeat and allows it to age longer' {
        $log = (Get-DispatchPaths -Root $script:root).Log
        $a = [DateTimeOffset]::Now.AddMinutes(-120).ToString('yyyy-MM-dd HH:mm zzz', [cultureinfo]::InvariantCulture)
        $b = [DateTimeOffset]::Now.AddMinutes(-50).ToString('yyyy-MM-dd HH:mm zzz', [cultureinfo]::InvariantCulture)
        Add-Content -LiteralPath $log -Value "- $a cycle ok: 0 candidates, 0 spawned, 0 deferred"
        Add-Content -LiteralPath $log -Value "- $b cycle quiet"
        $s = Get-DispatchStatus -Root $script:root
        $s.MinutesSinceCycle | Should -BeGreaterOrEqual 49
        $s.MinutesSinceCycle | Should -BeLessThan 60
        $s.LastCycleKind | Should -Be 'quiet'
        $s.StaleAfterMinutes | Should -Be 90
    }
    It 'keeps the 30 minute stale limit after an ordinary heartbeat' {
        $stamp = [DateTimeOffset]::Now.AddMinutes(-5).ToString('yyyy-MM-dd HH:mm zzz', [cultureinfo]::InvariantCulture)
        Add-Content -LiteralPath (Get-DispatchPaths -Root $script:root).Log -Value "- $stamp cycle ok: 0 candidates, 0 spawned, 0 deferred"
        $s = Get-DispatchStatus -Root $script:root
        $s.LastCycleKind | Should -Be 'ok'
        $s.StaleAfterMinutes | Should -Be 30
    }
    It 'returns null minutes when no heartbeat exists' {
        $stamp = [DateTimeOffset]::Now.ToString('yyyy-MM-dd HH:mm zzz', [cultureinfo]::InvariantCulture)
        Add-Content -LiteralPath (Get-DispatchPaths -Root $script:root).Log -Value "- $stamp dry-run ok: 0 candidates, 0 would-spawn, 0 deferred"
        Add-DispatchLedgerEntry -Key 'a' -Kind jira-triage -Action spawned -Root $script:root | Out-Null
        $s = Get-DispatchStatus -Root $script:root
        $s.MinutesSinceCycle | Should -BeNullOrEmpty
        $s.LastCycleUtc | Should -BeNullOrEmpty
    }
}

Describe 'Dispatch fix round 1' {
    BeforeEach { $script:root = Join-Path $TestDrive ([guid]::NewGuid()); New-Item -ItemType Directory $script:root | Out-Null }

    It 'seeds an empty key list into an empty ledger and returns 0' {
        Initialize-DispatchLedger -Keys @() -Kind jira-triage -Root $script:root | Should -Be 0
    }
    It 'reports SpawnedToday and PendingInbox from Get-DispatchStatus' {
        Add-DispatchLedgerEntry -Key 'a' -Kind jira-triage -Action spawned -Root $script:root | Out-Null
        $inbox = (Get-DispatchPaths -Root $script:root).Inbox
        New-Item -ItemType Directory $inbox -Force | Out-Null
        Set-Content (Join-Path $inbox 'x.md') "---`nkind: slack-reply`n---`nhello"
        $s = Get-DispatchStatus -Root $script:root
        $s.SpawnedToday | Should -Be 1
        $s.PendingInbox | Should -Be 1
    }
    It 'does not glue a new entry onto a truncated newline-less last line' {
        $p = (Get-DispatchPaths -Root $script:root).Ledger
        [IO.File]::WriteAllText($p, '{"ts":"2026-10-29T0')
        Add-DispatchLedgerEntry -Key 'fresh' -Kind jira-triage -Action spawned -Root $script:root | Out-Null
        Test-DispatchSeen -Key 'fresh' -Root $script:root -WarningVariable w -WarningAction SilentlyContinue | Should -BeTrue
        @($w).Count | Should -Be 1
    }
}

Describe 'Dispatch quiet hours' {
    It 'is active on a weekday between 07:00 and 18:00 Mountain' {
        $q = Get-DispatchQuietHours -Now ([datetime]'2026-12-01T19:00:00Z')
        $q.Quiet | Should -BeFalse
        $q.WakeSeconds | Should -BeNullOrEmpty
        (Get-DispatchQuietHours -Now ([datetime]'2026-12-07T14:00:00Z')).Quiet | Should -BeFalse
        (Get-DispatchQuietHours -Now ([datetime]'2026-12-02T00:59:59Z')).Quiet | Should -BeFalse
    }
    It 'is quiet on a weekday evening until 07:00 the next morning, waking hourly' {
        $q = Get-DispatchQuietHours -Now ([datetime]'2026-12-02T02:00:00Z')
        $q.Quiet | Should -BeTrue
        $q.EndsUtc | Should -Be ([datetime]'2026-12-02T14:00:00Z').ToUniversalTime()
        $q.WakeSeconds | Should -Be 3600
        (Get-DispatchQuietHours -Now ([datetime]'2026-12-02T01:00:00Z')).Quiet | Should -BeTrue
    }
    It 'never sleeps past the end of quiet hours' {
        (Get-DispatchQuietHours -Now ([datetime]'2026-12-01T13:30:00Z')).WakeSeconds | Should -Be 1800
        (Get-DispatchQuietHours -Now ([datetime]'2026-12-01T13:59:50Z')).WakeSeconds | Should -Be 60
    }
    It 'is quiet all weekend, from Friday 18:00 to Monday 07:00' {
        $friday = Get-DispatchQuietHours -Now ([datetime]'2026-12-05T01:00:00Z')
        $friday.Quiet | Should -BeTrue
        $friday.EndsUtc | Should -Be ([datetime]'2026-12-07T14:00:00Z').ToUniversalTime()
        $saturday = Get-DispatchQuietHours -Now ([datetime]'2026-12-05T19:00:00Z')
        $saturday.Quiet | Should -BeTrue
        $saturday.EndsUtc | Should -Be ([datetime]'2026-12-07T14:00:00Z').ToUniversalTime()
        $saturday.WakeSeconds | Should -Be 3600
        (Get-DispatchQuietHours -Now ([datetime]'2026-12-06T19:00:00Z')).Quiet | Should -BeTrue
    }
    It 'follows daylight time' {
        $q = Get-DispatchQuietHours -Now ([datetime]'2026-07-01T12:30:00Z')
        $q.Quiet | Should -BeTrue
        $q.EndsUtc | Should -Be ([datetime]'2026-07-01T13:00:00Z').ToUniversalTime()
        $q.WakeSeconds | Should -Be 1800
        (Get-DispatchQuietHours -Now ([datetime]'2026-07-01T13:00:00Z')).Quiet | Should -BeFalse
    }
}

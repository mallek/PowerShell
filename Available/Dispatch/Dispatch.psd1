@{
    RootModule = 'Dispatch.psm1'
    ModuleVersion = '1.3.0'
    GUID = 'c41b7e68-2d95-4f03-8a1e-6b9d0f5a72c3'
    Author = 'Travis Haley'
    CompanyName = 'Personal'
    Copyright = '(c) 2026 Travis Haley. All rights reserved.'
    Description = 'Dispatch - deterministic state primitives for the vehicle dispatcher: JSONL ledger, spawn caps, PAUSE file, slugs, inbox, and status.'
    PowerShellVersion = '7.0'
    FunctionsToExport = @(
        'Get-DispatchPaths'
        'Test-DispatchPaused'
        'Test-DispatchSeen'
        'Add-DispatchLedgerEntry'
        'Get-DispatchBudget'
        'New-DispatchSlug'
        'Initialize-DispatchLedger'
        'Write-DispatchLog'
        'Get-DispatchInbox'
        'Complete-DispatchInbox'
        'Get-DispatchStatus'
        'Get-DispatchQuietHours'
    )
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
    PrivateData = @{
        PSData = @{
            Tags = @('AI', 'Claude', 'Productivity', 'Dispatch', 'Ledger')
            ReleaseNotes = @'
Version 1.3.0
- Get-DispatchQuietHours: quiet hours for the dispatcher loop. Active hours are Monday to Friday, 07:00 to 18:00 America/Denver; everything else is quiet. Returns Quiet, EndsUtc and WakeSeconds (the time left until active hours, held to the wake timer's 60 to 3600 second range, so a quiet wake never sleeps past 07:00).
- Get-DispatchStatus: "cycle quiet" counts as a heartbeat. The result gains LastCycleKind (ok, degraded, paused or quiet) and StaleAfterMinutes (30, or 90 after a quiet heartbeat, because quiet wakes are up to an hour apart).

Version 1.2.0
- Get-DispatchBudget: one-day cap override. When -PerDay is not passed, <Root>\budget-override.json ({"date":"yyyy-MM-dd","perDay":N,"reason":"..."}) replaces the daily cap while "date" is today's America/Denver date, and lapses by itself at midnight. A missing, malformed or other-day file leaves the default; an explicit -PerDay wins. The result gains PerDay and Overridden.

Version 1.1.0
- Get-DispatchStatus: LastCycleUtc and MinutesSinceCycle now come from the newest log.md heartbeat ("cycle ok", "cycle degraded" or "cycle paused"), parsed with ParseExact 'yyyy-MM-dd HH:mm zzz'. Ledger entries and "dry-run" lines are ignored, so a quiet dispatcher no longer looks stale and a dry run no longer looks like a live cycle. Both are null when no heartbeat exists.

Version 1.0.0
- Get-DispatchPaths, Test-DispatchPaused: resolve the dispatcher state layout and the PAUSE kill switch.
- Test-DispatchSeen, Add-DispatchLedgerEntry, Initialize-DispatchLedger: JSONL ledger of acted-on items; malformed lines are skipped with a warning; first-run seeding refuses a populated ledger without -Force.
- Get-DispatchBudget: per-cycle and per-day spawn caps, with the day counted on the America/Denver calendar date.
- New-DispatchSlug: deterministic lowercase slugs from kind and key.
- Write-DispatchLog, Get-DispatchInbox, Complete-DispatchInbox, Get-DispatchStatus: log, draft inbox, and status summary.
'@
        }
    }
}

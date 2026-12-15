. "$PSScriptRoot\..\..\Core\MachineConfig.ps1"

$script:DefaultRoot = Get-MachineSetting -Module Dispatch -Name root -Default (Join-Path $HOME 'marvin\state\dispatcher')
$script:ActiveStartHour = 7
$script:ActiveEndHour = 18
$script:MinWakeSeconds = 60
$script:MaxWakeSeconds = 3600
$script:StaleAfterMinutes = 30
$script:QuietStaleAfterMinutes = 90

function Get-DispatchTimeZone {
    try {
        return [TimeZoneInfo]::FindSystemTimeZoneById('America/Denver')
    } catch {
        return [TimeZoneInfo]::FindSystemTimeZoneById('Mountain Standard Time')
    }
}

function ConvertTo-DispatchUtc {
    param($Value)

    if ($Value -is [datetime]) {
        return $Value.ToUniversalTime()
    }
    return [DateTimeOffset]::Parse([string]$Value, [cultureinfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeUniversal).UtcDateTime
}

function Get-DispatchMountainDate {
    param([datetime]$Utc)

    return [TimeZoneInfo]::ConvertTimeFromUtc($Utc.ToUniversalTime(), (Get-DispatchTimeZone)).Date
}

function Read-DispatchLedgerLines {
    param([string]$Root = $script:DefaultRoot)

    $ledger = (Get-DispatchPaths -Root $Root).Ledger
    if (-not (Test-Path -LiteralPath $ledger)) {
        return [string[]]@()
    }
    $stream = [IO.FileStream]::new($ledger, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
    try {
        $reader = [IO.StreamReader]::new($stream)
        try {
            return [string[]]@($reader.ReadToEnd() -split "\r?\n")
        } finally {
            $reader.Dispose()
        }
    } finally {
        $stream.Dispose()
    }
}

function Get-DispatchSpawnedToday {
    [CmdletBinding()]
    param(
        [datetime]$Now = [DateTime]::UtcNow,
        [string]$Root = $script:DefaultRoot
    )

    $today = Get-DispatchMountainDate -Utc $Now
    $count = 0
    foreach ($entry in Read-DispatchLedger -Root $Root) {
        if ($entry.action -eq 'spawned' -and (Get-DispatchMountainDate -Utc (ConvertTo-DispatchUtc $entry.ts)) -eq $today) {
            $count++
        }
    }
    return $count
}

function Read-DispatchLedger {
    [CmdletBinding()]
    param([string]$Root = $script:DefaultRoot)

    foreach ($line in Read-DispatchLedgerLines -Root $Root) {
        if ([string]::IsNullOrWhiteSpace($line)) {
            continue
        }
        try {
            $line | ConvertFrom-Json -ErrorAction Stop
        } catch {
            Write-Warning "Skipping malformed ledger line: $line"
        }
    }
}

function Get-DispatchPaths {
    <#
    .SYNOPSIS
    Resolves the dispatcher state file and directory locations under a root.
    #>
    [CmdletBinding()]
    param([string]$Root = $script:DefaultRoot)

    return @{
        Root = $Root
        Ledger = Join-Path $Root 'ledger.jsonl'
        Log = Join-Path $Root 'log.md'
        Candidates = Join-Path $Root 'candidates.md'
        Scorecard = Join-Path $Root 'triage-scorecard.md'
        Inbox = Join-Path $Root 'inbox'
        InboxDone = Join-Path (Join-Path $Root 'inbox') 'done'
        Pause = Join-Path $Root 'PAUSE'
    }
}

function Test-DispatchPaused {
    <#
    .SYNOPSIS
    Returns true when the PAUSE file exists.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([string]$Root = $script:DefaultRoot)

    return [bool](Test-Path -LiteralPath (Get-DispatchPaths -Root $Root).Pause)
}

function Test-DispatchSeen {
    <#
    .SYNOPSIS
    Returns true when a key already appears in the ledger. Malformed lines are skipped with a warning.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][string]$Key,
        [string]$Root = $script:DefaultRoot
    )

    foreach ($entry in Read-DispatchLedger -Root $Root) {
        if ($entry.key -eq $Key) {
            return $true
        }
    }
    return $false
}

function Add-DispatchLedgerEntry {
    <#
    .SYNOPSIS
    Appends one entry to the ledger as a single JSON line and returns it.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Key,
        [Parameter(Mandatory)][ValidateSet('slack-new-work', 'slack-review', 'jira-triage')][string]$Kind,
        [Parameter(Mandatory)][ValidateSet('spawned', 'seeded', 'skipped', 'dry-run')][string]$Action,
        [string]$Slug,
        [string]$Reason,
        [string]$Root = $script:DefaultRoot
    )

    $ledger = (Get-DispatchPaths -Root $Root).Ledger
    New-Item -ItemType Directory -Path (Split-Path -Parent $ledger) -Force | Out-Null
    $entry = [ordered]@{
        ts = [DateTime]::UtcNow.ToString('o')
        key = $Key
        kind = $Kind
        action = $Action
        slug = $Slug
        reason = $Reason
    }
    $line = $entry | ConvertTo-Json -Compress
    if (Test-Path -LiteralPath $ledger) {
        $stream = [IO.FileStream]::new($ledger, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        try {
            if ($stream.Length -gt 0) {
                $stream.Seek(-1, [IO.SeekOrigin]::End) | Out-Null
                if ($stream.ReadByte() -ne 10) {
                    $line = "`n$line"
                }
            }
        } finally {
            $stream.Dispose()
        }
    }
    Add-Content -LiteralPath $ledger -Value $line
    return [pscustomobject]$entry
}

function Get-DispatchBudgetOverride {
    [CmdletBinding()]
    param(
        [datetime]$Now = [DateTime]::UtcNow,
        [string]$Root = $script:DefaultRoot
    )

    $path = Join-Path $Root 'budget-override.json'
    if (-not (Test-Path -LiteralPath $path)) {
        return $null
    }
    try {
        $override = Get-Content -Raw -LiteralPath $path | ConvertFrom-Json -ErrorAction Stop
    } catch {
        Write-Warning "Ignoring malformed budget override: $path"
        return $null
    }
    $date = $override.date
    if ($date -is [datetime]) {
        $date = $date.ToString('yyyy-MM-dd')
    }
    $today = (Get-DispatchMountainDate -Utc $Now).ToString('yyyy-MM-dd')
    if ([string]$date -ne $today) {
        return $null
    }
    $perDay = 0
    if (-not [int]::TryParse([string]$override.perDay, [ref]$perDay) -or $perDay -lt 1) {
        Write-Warning "Ignoring budget override with no usable perDay: $path"
        return $null
    }
    return $perDay
}

function Get-DispatchBudget {
    <#
    .SYNOPSIS
    Returns the remaining per-cycle and per-day spawn allowance. The day is the America/Denver calendar date.
    .DESCRIPTION
    When -PerDay is not passed, a one-day override is read from <Root>\budget-override.json:
    {"date":"yyyy-MM-dd","perDay":16,"reason":"..."}. It applies only while "date" is today's
    America/Denver date, so it lapses by itself at midnight. A missing, malformed or other-day file
    leaves the default cap. An explicit -PerDay always wins.
    #>
    [CmdletBinding()]
    param(
        [int]$PerCycle = 2,
        [int]$PerDay = 10,
        [int]$SpawnedThisCycle = 0,
        [datetime]$Now = [DateTime]::UtcNow,
        [string]$Root = $script:DefaultRoot
    )

    $effectivePerDay = $PerDay
    $overridden = $false
    if (-not $PSBoundParameters.ContainsKey('PerDay')) {
        $override = Get-DispatchBudgetOverride -Now $Now -Root $Root
        if ($null -ne $override) {
            $effectivePerDay = $override
            $overridden = $true
        }
    }

    $spawnedToday = Get-DispatchSpawnedToday -Now $Now -Root $Root
    return [pscustomobject]@{
        CycleRemaining = [Math]::Max(0, $PerCycle - $SpawnedThisCycle)
        DayRemaining = [Math]::Max(0, $effectivePerDay - $spawnedToday)
        PerDay = $effectivePerDay
        Overridden = $overridden
    }
}

function New-DispatchSlug {
    <#
    .SYNOPSIS
    Derives a deterministic lowercase slug from a kind and key.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$Kind,
        [Parameter(Mandatory)][string]$Key
    )

    $clean = { param($text) ($text.ToLowerInvariant() -replace '[^a-z0-9-]', '-').Trim('-') }
    switch ($Kind) {
        'slack-new-work' {
            $stamp = if ($Key -match ':(.+)$') { $Matches[1] } else { $Key }
            return & $clean "new-work-$stamp"
        }
        'slack-review' {
            return & $clean "$Key-review"
        }
        default {
            return & $clean $Key
        }
    }
}

function Initialize-DispatchLedger {
    <#
    .SYNOPSIS
    Seeds the ledger with existing keys so a first run does not act on history. Returns the count added.
    #>
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][AllowEmptyString()][string[]]$Keys,
        [Parameter(Mandatory)][ValidateSet('slack-new-work', 'slack-review', 'jira-triage')][string]$Kind,
        [string]$Root = $script:DefaultRoot,
        [switch]$Force
    )

    $ledger = (Get-DispatchPaths -Root $Root).Ledger
    if (-not $Force) {
        foreach ($line in Read-DispatchLedgerLines -Root $Root) {
            if (-not [string]::IsNullOrWhiteSpace($line)) {
                throw 'Ledger already has entries; pass -Force to seed anyway'
            }
        }
    }

    $seen = @{}
    foreach ($entry in Read-DispatchLedger -Root $Root) {
        $seen[$entry.key] = $true
    }
    $added = 0
    foreach ($key in $Keys) {
        if ($seen.ContainsKey($key)) {
            continue
        }
        Add-DispatchLedgerEntry -Key $key -Kind $Kind -Action seeded -Reason 'first-run seed' -Root $Root | Out-Null
        $seen[$key] = $true
        $added++
    }
    return $added
}

function Write-DispatchLog {
    <#
    .SYNOPSIS
    Appends a timestamped line to log.md.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Message,
        [string]$Root = $script:DefaultRoot
    )

    $log = (Get-DispatchPaths -Root $Root).Log
    New-Item -ItemType Directory -Path (Split-Path -Parent $log) -Force | Out-Null
    Add-Content -LiteralPath $log -Value ('- {0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm zzz'), $Message)
}

function Get-DispatchInbox {
    <#
    .SYNOPSIS
    Lists pending inbox draft files with their front matter. Files in inbox\done are excluded.
    #>
    [CmdletBinding()]
    param([string]$Root = $script:DefaultRoot)

    $inbox = (Get-DispatchPaths -Root $Root).Inbox
    if (-not (Test-Path -LiteralPath $inbox)) {
        return
    }
    foreach ($file in Get-ChildItem -LiteralPath $inbox -Filter '*.md' -File) {
        $meta = @{}
        $lines = @(Get-Content -LiteralPath $file.FullName)
        if ($lines.Count -gt 0 -and $lines[0].Trim() -eq '---') {
            for ($i = 1; $i -lt $lines.Count -and $lines[$i].Trim() -ne '---'; $i++) {
                if ($lines[$i] -match '^(kind|slug|target|created):\s*(.*)$') {
                    $meta[$Matches[1]] = $Matches[2].Trim()
                }
            }
        }
        [pscustomobject]@{
            Name = $file.Name
            Path = $file.FullName
            Kind = $meta['kind']
            Slug = $meta['slug']
            Target = $meta['target']
            Created = $meta['created']
        }
    }
}

function Complete-DispatchInbox {
    <#
    .SYNOPSIS
    Moves an inbox file into inbox\done.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Name,
        [string]$Root = $script:DefaultRoot
    )

    $paths = Get-DispatchPaths -Root $Root
    New-Item -ItemType Directory -Path $paths.InboxDone -Force | Out-Null
    Move-Item -LiteralPath (Join-Path $paths.Inbox $Name) -Destination (Join-Path $paths.InboxDone $Name) -Force
}

function Get-DispatchQuietHours {
    <#
    .SYNOPSIS
    Says whether the dispatcher is in quiet hours and how long to sleep before the next wake.
    Active hours are Monday to Friday, 07:00 to 18:00 America/Denver; everything else is quiet.
    WakeSeconds never sleeps past the end of quiet hours and stays inside the wake timer's
    60 to 3600 second range.
    #>
    [CmdletBinding()]
    param(
        [datetime]$Now = [DateTime]::UtcNow
    )

    $tz = Get-DispatchTimeZone
    $nowUtc = $Now.ToUniversalTime()
    $local = [TimeZoneInfo]::ConvertTimeFromUtc($nowUtc, $tz)
    $weekend = $local.DayOfWeek -in @([DayOfWeek]::Saturday, [DayOfWeek]::Sunday)
    $active = (-not $weekend) -and $local.Hour -ge $script:ActiveStartHour -and $local.Hour -lt $script:ActiveEndHour
    if ($active) {
        return [pscustomobject]@{
            Quiet = $false
            EndsUtc = $null
            WakeSeconds = $null
        }
    }

    $endsUtc = $null
    foreach ($offset in 0..3) {
        $day = $local.Date.AddDays($offset)
        if ($day.DayOfWeek -in @([DayOfWeek]::Saturday, [DayOfWeek]::Sunday)) {
            continue
        }
        $start = [DateTime]::SpecifyKind($day.AddHours($script:ActiveStartHour), [DateTimeKind]::Unspecified)
        if ($start -gt $local) {
            $endsUtc = [TimeZoneInfo]::ConvertTimeToUtc($start, $tz)
            break
        }
    }

    $remaining = [int][Math]::Ceiling(($endsUtc - $nowUtc).TotalSeconds)
    return [pscustomobject]@{
        Quiet = $true
        EndsUtc = $endsUtc
        WakeSeconds = [Math]::Min($script:MaxWakeSeconds, [Math]::Max($script:MinWakeSeconds, $remaining))
    }
}

function Get-DispatchStatus {
    <#
    .SYNOPSIS
    Summarizes pause state, pending inbox, spawns today, and time since the last cycle heartbeat
    (the newest cycle ok, cycle degraded, cycle paused, or cycle quiet line in log.md; dry-run
    lines and the ledger are ignored). StaleAfterMinutes is how long that heartbeat may age
    before the dispatcher counts as stale: longer after a quiet heartbeat, because quiet wakes
    are up to an hour apart.
    #>
    [CmdletBinding()]
    param(
        [datetime]$Now = [DateTime]::UtcNow,
        [string]$Root = $script:DefaultRoot
    )

    $paths = Get-DispatchPaths -Root $Root
    $spawnedToday = Get-DispatchSpawnedToday -Now $Now -Root $Root
    $last = $null
    $kind = $null
    if (Test-Path -LiteralPath $paths.Log) {
        $pattern = '^- (\d{4}-\d\d-\d\d \d\d:\d\d [+-]\d\d:\d\d) cycle (ok|degraded|paused|quiet)'
        $lastLine = Get-Content -LiteralPath $paths.Log | Where-Object { $_ -match $pattern } | Select-Object -Last 1
        if ($lastLine -match $pattern) {
            $last = [DateTimeOffset]::ParseExact($Matches[1], 'yyyy-MM-dd HH:mm zzz', [cultureinfo]::InvariantCulture).UtcDateTime
            $kind = $Matches[2]
        }
    }

    $staleAfter = $script:StaleAfterMinutes
    if ($kind -eq 'quiet') {
        $staleAfter = $script:QuietStaleAfterMinutes
    }

    $minutes = $null
    if ($null -ne $last) {
        $minutes = [int][Math]::Floor(($Now.ToUniversalTime() - $last).TotalMinutes)
    }
    return [pscustomobject]@{
        Paused = Test-DispatchPaused -Root $Root
        PendingInbox = @(Get-DispatchInbox -Root $Root).Count
        SpawnedToday = $spawnedToday
        LastCycleUtc = $last
        MinutesSinceCycle = $minutes
        LastCycleKind = $kind
        StaleAfterMinutes = $staleAfter
    }
}

Export-ModuleMember -Function Get-DispatchPaths, Test-DispatchPaused, Test-DispatchSeen, Add-DispatchLedgerEntry, Get-DispatchBudget, New-DispatchSlug, Initialize-DispatchLedger, Write-DispatchLog, Get-DispatchInbox, Complete-DispatchInbox, Get-DispatchStatus, Get-DispatchQuietHours

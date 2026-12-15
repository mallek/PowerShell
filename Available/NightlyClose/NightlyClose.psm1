. "$PSScriptRoot\..\..\Core\MachineConfig.ps1"

$script:DefaultHome = Join-Path $HOME 'marvin'
$script:ProjectsRoot = Join-Path $env:USERPROFILE '.claude\projects'
$script:SkillDir = Join-Path $env:USERPROFILE '.claude\skills\nightly-close'
$script:TaskName = 'marvin-nightly-close'
# Whose GitHub, which Jira site and which Jira project the close reports on. They
# name an employer, so they come from machine.json (settings.NightlyClose) and are
# not written in this repo. Without one, that source is reported as not read.
$script:GitHubOwner = Get-MachineSetting -Module NightlyClose -Name gitHubOwner
$script:DefaultJiraSite = Get-MachineSetting -Module NightlyClose -Name jiraSite
$script:JiraProject = Get-MachineSetting -Module NightlyClose -Name jiraProject
if ($script:JiraProject -and $script:JiraProject -notmatch '^[A-Za-z][A-Za-z0-9_]*$') {
    Write-Warning "Ignoring settings.NightlyClose.jiraProject '$($script:JiraProject)': not a Jira project key."
    $script:JiraProject = $null
}
$script:CatchUpDays = 7
$script:MaxDatesPerRun = 3
$script:ActiveMinutes = 30
$script:TodayFromHour = 18
$script:SessionDigestChars = 40000
$script:EvidenceChars = 220000
$script:DriftKeep = 7
$script:DriftPrefix = 'Nightly close '
$script:SessionVariables = @(
    'CLAUDE_CODE_CHILD_SESSION'
    'CLAUDE_CODE_SESSION_ID'
    'CLAUDE_CODE_SESSION_ATTENDED'
    'CLAUDE_CODE_MESSAGING_SOCKET'
    'CLAUDE_CODE_MESSAGING_TOKEN'
    'CLAUDE_CODE_ENTRYPOINT'
    'CLAUDE_CODE_EXECPATH'
    'CLAUDE_PID'
    'CLAUDE_EFFORT'
    'CLAUDECODE'
)
$script:NotableCommand = '(?i)\bgit\s+(commit|push|merge|tag|revert)\b|\bgh\s+pr\s+(create|merge|review|ready|comment|close|edit)\b|\bgh\s+release\b|\bloops\s+(add|close|drop|start|wait|mine|hold|set)\b|\baws\s+s3\s+(cp|mv|rm)\b|\bdotnet\s+ef\b'
$script:NotableMcp = '(?i)^mcp__.*(transition|editJira|createJira|addOrEdit|createConfluence|updateConfluence|send_message|schedule_message|schedule_release|create_release|start_release|complete_release|add_repository|approve_|extend_deployment|refresh_deployment|update_service|create_deployment|delete_deployment|pause_deployment|resume_deployment|save_store_settings|upsert_|produce_|create_event|update_event|create_draft|reply|forward)'

function Get-NightlyCloseTimeZone {
    try {
        return [TimeZoneInfo]::FindSystemTimeZoneById('America/Denver')
    } catch {
        return [TimeZoneInfo]::FindSystemTimeZoneById('Mountain Standard Time')
    }
}

function ConvertTo-NightlyCloseLocal {
    param([datetime]$Utc)

    return [TimeZoneInfo]::ConvertTimeFromUtc([datetime]::SpecifyKind($Utc, [DateTimeKind]::Utc), (Get-NightlyCloseTimeZone))
}

function ConvertTo-NightlyCloseUtc {
    param($Value)

    if ($Value -is [datetime]) {
        return $Value.ToUniversalTime()
    }
    $text = [regex]::Replace(([string]$Value).Trim(), '([+-]\d\d)(\d\d)$', '$1:$2')
    return [DateTimeOffset]::Parse($text, [cultureinfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeUniversal).UtcDateTime
}

function Get-NightlyCloseNow {
    return ConvertTo-NightlyCloseLocal -Utc ([datetime]::UtcNow)
}

function Get-NightlyCloseDayWindow {
    param([Parameter(Mandatory)][string]$Date)

    $day = [datetime]::ParseExact($Date, 'yyyy-MM-dd', [cultureinfo]::InvariantCulture)
    $zone = Get-NightlyCloseTimeZone
    return [pscustomobject]@{
        Date = $Date
        Weekday = $day.DayOfWeek.ToString()
        StartUtc = [TimeZoneInfo]::ConvertTimeToUtc([datetime]::SpecifyKind($day, [DateTimeKind]::Unspecified), $zone)
        EndUtc = [TimeZoneInfo]::ConvertTimeToUtc([datetime]::SpecifyKind($day.AddDays(1), [DateTimeKind]::Unspecified), $zone)
    }
}

function Get-NightlyClosePaths {
    param([string]$Root = $script:DefaultHome)

    $state = Join-Path $Root 'state\nightly-close'
    return [pscustomobject]@{
        Home = $Root
        State = $state
        Log = Join-Path $state 'log.md'
        Pending = Join-Path $state 'pending.md'
        Closed = Join-Path $state 'closed.json'
        Evidence = Join-Path $Root 'logs\nightly-close'
        Sessions = Join-Path $Root 'sessions'
        Current = Join-Path $Root 'state\current.md'
        Skunkworks = Join-Path $Root 'state\skunkworks.md'
        Env = Join-Path $Root '.env'
        DispatcherLog = Join-Path $Root 'state\dispatcher\log.md'
        Prompt = Join-Path $script:SkillDir 'close-prompt.md'
    }
}

function Write-NightlyCloseLog {
    param(
        [Parameter(Mandatory)][string]$Message,
        [string]$Root = $script:DefaultHome
    )

    $paths = Get-NightlyClosePaths -Root $Root
    if (-not (Test-Path -LiteralPath $paths.State)) {
        New-Item -ItemType Directory -Path $paths.State -Force | Out-Null
    }
    $now = [DateTimeOffset]::new((Get-NightlyCloseNow), (Get-NightlyCloseTimeZone).GetUtcOffset([datetime]::UtcNow))
    $line = '- {0} {1}' -f $now.ToString('yyyy-MM-dd HH:mm zzz', [cultureinfo]::InvariantCulture), (($Message -replace '\s+', ' ').Trim())
    Add-Content -LiteralPath $paths.Log -Value $line -Encoding utf8
    return $line
}

function Read-NightlyCloseClosed {
    param([string]$Root = $script:DefaultHome)

    $closed = @{}
    $file = (Get-NightlyClosePaths -Root $Root).Closed
    if (Test-Path -LiteralPath $file) {
        try {
            $data = Get-Content -Raw -LiteralPath $file | ConvertFrom-Json -AsHashtable
            foreach ($key in $data.Keys) {
                $closed[$key] = ConvertTo-NightlyCloseUtc -Value $data[$key]
            }
        } catch {
            Write-Warning "closed.json could not be read: $($_.Exception.Message)"
        }
    }
    return $closed
}

function Set-NightlyCloseClosed {
    param(
        [Parameter(Mandatory)][string]$Date,
        [Parameter(Mandatory)][datetime]$Utc,
        [string]$Root = $script:DefaultHome
    )

    $paths = Get-NightlyClosePaths -Root $Root
    if (-not (Test-Path -LiteralPath $paths.State)) {
        New-Item -ItemType Directory -Path $paths.State -Force | Out-Null
    }
    $closed = Read-NightlyCloseClosed -Root $Root
    $closed[$Date] = $Utc
    $ordered = [ordered]@{}
    foreach ($key in ($closed.Keys | Sort-Object)) {
        $ordered[$key] = ([datetime]$closed[$key]).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ', [cultureinfo]::InvariantCulture)
    }
    Set-Content -LiteralPath $paths.Closed -Value ($ordered | ConvertTo-Json) -Encoding utf8
}

function Get-NightlyCloseEnvValue {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Name
    )

    if (-not (Test-Path -LiteralPath $Path)) {
        return $null
    }
    foreach ($line in [IO.File]::ReadAllLines($Path)) {
        if ($line -match ('^\s*' + [regex]::Escape($Name) + '\s*=\s*(.*)$')) {
            $value = $Matches[1].Trim().Trim('"').Trim("'")
            if ($value) {
                return $value
            }
        }
    }
    return $null
}

function Limit-NightlyCloseText {
    param(
        [string]$Text,
        [int]$Max = 600
    )

    if (-not $Text) {
        return ''
    }
    $flat = ($Text -replace '\s+', ' ').Trim()
    if ($flat.Length -le $Max) {
        return $flat
    }
    return $flat.Substring(0, $Max) + ' [cut]'
}

function ConvertTo-NightlyClosePrompt {
    param([string]$Text)

    if (-not $Text) {
        return ''
    }
    $clean = [regex]::Replace($Text, '(?s)<system-reminder[^>]*>.*?</system-reminder[^>]*>', ' ')
    $command = [regex]::Match($clean, '(?s)<command-name>(.*?)</command-name>')
    if ($command.Success) {
        $arguments = [regex]::Match($clean, '(?s)<command-args>(.*?)</command-args>')
        $clean = $command.Groups[1].Value.Trim()
        if ($arguments.Success -and $arguments.Groups[1].Value.Trim()) {
            $clean += ' ' + $arguments.Groups[1].Value.Trim()
        }
    }
    return Limit-NightlyCloseText -Text $clean -Max 600
}

function Get-NightlyCloseJsonProperty {
    param(
        $Element,
        [Parameter(Mandatory)][string]$Name
    )

    $found = [System.Text.Json.JsonElement]::new()
    if ($Element.ValueKind -eq [System.Text.Json.JsonValueKind]::Object -and $Element.TryGetProperty($Name, [ref]$found)) {
        return $found
    }
    return $null
}

function Get-NightlyCloseJsonString {
    param(
        $Element,
        [Parameter(Mandatory)][string]$Name
    )

    $found = Get-NightlyCloseJsonProperty -Element $Element -Name $Name
    if ($null -ne $found -and $found.ValueKind -eq [System.Text.Json.JsonValueKind]::String) {
        return $found.GetString()
    }
    return $null
}

function Read-NightlyCloseTranscript {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][datetime]$StartUtc,
        [Parameter(Mandatory)][datetime]$EndUtc
    )

    $dayStrings = [Collections.Generic.List[string]]::new()
    for ($day = $StartUtc.Date; $day -le $EndUtc.Date; $day = $day.AddDays(1)) {
        $dayStrings.Add('"timestamp":"' + $day.ToString('yyyy-MM-dd', [cultureinfo]::InvariantCulture))
    }
    $title = $null
    $cwd = $null
    $events = [Collections.Generic.List[object]]::new()
    $files = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $stream = [IO.FileStream]::new($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
    try {
        $reader = [IO.StreamReader]::new($stream, [Text.Encoding]::UTF8)
        try {
            while ($null -ne ($line = $reader.ReadLine())) {
                if ($line.Length -lt 20) {
                    continue
                }
                if ($line.StartsWith('{"type":"ai-title"')) {
                    try {
                        $titleDoc = [System.Text.Json.JsonDocument]::Parse($line)
                        try {
                            $value = Get-NightlyCloseJsonString -Element $titleDoc.RootElement -Name 'aiTitle'
                            if ($value) {
                                $title = $value
                            }
                        } finally {
                            $titleDoc.Dispose()
                        }
                    } catch {
                        Write-Verbose "title line skipped in $Path"
                    }
                    continue
                }
                if ($line.StartsWith('{"type":"api-request')) {
                    continue
                }
                $isAssistant = $line.Contains('"type":"assistant"')
                $isPrompt = $line.Contains('"origin":{"kind":"human"}') -or $line.Contains('"origin":{"kind":"peer"')
                if (-not ($isAssistant -or $isPrompt)) {
                    continue
                }
                $inDay = $false
                foreach ($dayString in $dayStrings) {
                    if ($line.Contains($dayString)) {
                        $inDay = $true
                        break
                    }
                }
                if (-not $inDay) {
                    continue
                }
                try {
                    $doc = [System.Text.Json.JsonDocument]::Parse($line)
                } catch {
                    continue
                }
                try {
                    $root = $doc.RootElement
                    $type = Get-NightlyCloseJsonString -Element $root -Name 'type'
                    if ($type -ne 'user' -and $type -ne 'assistant') {
                        continue
                    }
                    $sidechain = Get-NightlyCloseJsonProperty -Element $root -Name 'isSidechain'
                    if ($null -ne $sidechain -and $sidechain.ValueKind -eq [System.Text.Json.JsonValueKind]::True) {
                        continue
                    }
                    $stamp = Get-NightlyCloseJsonString -Element $root -Name 'timestamp'
                    if (-not $stamp) {
                        continue
                    }
                    $utc = [DateTimeOffset]::Parse($stamp, [cultureinfo]::InvariantCulture).UtcDateTime
                    if ($utc -lt $StartUtc -or $utc -ge $EndUtc) {
                        continue
                    }
                    if (-not $cwd) {
                        $cwd = Get-NightlyCloseJsonString -Element $root -Name 'cwd'
                    }
                    $message = Get-NightlyCloseJsonProperty -Element $root -Name 'message'
                    if ($null -eq $message) {
                        continue
                    }
                    $content = Get-NightlyCloseJsonProperty -Element $message -Name 'content'
                    if ($null -eq $content) {
                        continue
                    }
                    if ($type -eq 'user') {
                        $origin = Get-NightlyCloseJsonProperty -Element $root -Name 'origin'
                        if ($null -eq $origin) {
                            continue
                        }
                        $kind = Get-NightlyCloseJsonString -Element $origin -Name 'kind'
                        if ($kind -eq 'peer') {
                            $from = Get-NightlyCloseJsonString -Element $origin -Name 'name'
                            $body = Get-NightlyCloseJsonString -Element $origin -Name 'body'
                            $events.Add([pscustomobject]@{ Utc = $utc; Kind = 'peer'; Text = ('{0}: {1}' -f $from, (Limit-NightlyCloseText -Text $body -Max 400)) })
                            continue
                        }
                        if ($kind -ne 'human') {
                            continue
                        }
                        $text = ''
                        if ($content.ValueKind -eq [System.Text.Json.JsonValueKind]::String) {
                            $text = $content.GetString()
                        } elseif ($content.ValueKind -eq [System.Text.Json.JsonValueKind]::Array) {
                            $parts = [Collections.Generic.List[string]]::new()
                            foreach ($block in $content.EnumerateArray()) {
                                if ((Get-NightlyCloseJsonString -Element $block -Name 'type') -eq 'text') {
                                    $parts.Add((Get-NightlyCloseJsonString -Element $block -Name 'text'))
                                }
                            }
                            $text = $parts -join ' '
                        }
                        $prompt = ConvertTo-NightlyClosePrompt -Text $text
                        if ($prompt) {
                            $events.Add([pscustomobject]@{ Utc = $utc; Kind = 'prompt'; Text = $prompt })
                        }
                        continue
                    }
                    if ($content.ValueKind -ne [System.Text.Json.JsonValueKind]::Array) {
                        continue
                    }
                    foreach ($block in $content.EnumerateArray()) {
                        $blockType = Get-NightlyCloseJsonString -Element $block -Name 'type'
                        if ($blockType -eq 'text') {
                            $said = Get-NightlyCloseJsonString -Element $block -Name 'text'
                            if ($said -and $said.Trim()) {
                                $events.Add([pscustomobject]@{ Utc = $utc; Kind = 'text'; Text = (Limit-NightlyCloseText -Text $said -Max 1800) })
                            }
                            continue
                        }
                        if ($blockType -ne 'tool_use') {
                            continue
                        }
                        $name = Get-NightlyCloseJsonString -Element $block -Name 'name'
                        $toolInput = Get-NightlyCloseJsonProperty -Element $block -Name 'input'
                        if (-not $name -or $null -eq $toolInput) {
                            continue
                        }
                        if ($name -eq 'Edit' -or $name -eq 'Write') {
                            $written = Get-NightlyCloseJsonString -Element $toolInput -Name 'file_path'
                            if ($written) {
                                [void]$files.Add($written)
                            }
                            continue
                        }
                        if ($name -eq 'Bash' -or $name -eq 'PowerShell') {
                            $commandText = Get-NightlyCloseJsonString -Element $toolInput -Name 'command'
                            if ($commandText -and $commandText -match $script:NotableCommand) {
                                $events.Add([pscustomobject]@{ Utc = $utc; Kind = 'tool'; Text = ('{0}: {1}' -f $name, (Limit-NightlyCloseText -Text $commandText -Max 300)) })
                            }
                            continue
                        }
                        if ($name -match $script:NotableMcp) {
                            $events.Add([pscustomobject]@{ Utc = $utc; Kind = 'tool'; Text = ('{0}: {1}' -f $name, (Limit-NightlyCloseText -Text $toolInput.GetRawText() -Max 300)) })
                        }
                    }
                } finally {
                    $doc.Dispose()
                }
            }
        } finally {
            $reader.Dispose()
        }
    } finally {
        $stream.Dispose()
    }
    $prompts = @($events | Where-Object { $_.Kind -eq 'prompt' })
    return [pscustomobject]@{
        Path = $Path
        SessionId = [IO.Path]::GetFileNameWithoutExtension($Path)
        Title = $title
        Cwd = $cwd
        Events = $events
        Files = @($files)
        Prompts = $prompts.Count
        FirstPromptUtc = if ($prompts.Count -gt 0) { $prompts[0].Utc } else { $null }
        LastPromptUtc = if ($prompts.Count -gt 0) { $prompts[-1].Utc } else { $null }
    }
}

function Format-NightlyCloseSession {
    param(
        [Parameter(Mandatory)]$Session,
        [int]$PromptMax = 600,
        [int]$AnswerMax = 700,
        [int]$ActionMax = 300
    )

    $text = [Text.StringBuilder]::new()
    $title = if ($Session.Title) { $Session.Title } else { '(untitled)' }
    [void]$text.AppendLine(('### Session: {0}' -f $title))
    [void]$text.AppendLine(('- folder `{0}`, id `{1}`, {2} prompt(s) from Travis between {3} and {4} MT' -f $Session.Cwd, $Session.SessionId.Substring(0, 8), $Session.Prompts, (ConvertTo-NightlyCloseLocal -Utc $Session.FirstPromptUtc).ToString('HH:mm'), (ConvertTo-NightlyCloseLocal -Utc $Session.LastPromptUtc).ToString('HH:mm')))
    $started = $false
    $closing = $null
    foreach ($entry in $Session.Events) {
        $time = (ConvertTo-NightlyCloseLocal -Utc $entry.Utc).ToString('HH:mm')
        if ($entry.Kind -eq 'prompt' -or $entry.Kind -eq 'peer') {
            if ($closing) {
                [void]$text.AppendLine(('  - session answered: {0}' -f (Limit-NightlyCloseText -Text $closing -Max $AnswerMax)))
                $closing = $null
            }
            $started = $true
            if ($entry.Kind -eq 'prompt') {
                [void]$text.AppendLine(('- {0} **Travis:** {1}' -f $time, (Limit-NightlyCloseText -Text $entry.Text -Max $PromptMax)))
            } else {
                [void]$text.AppendLine(('- {0} message from another session, {1}' -f $time, (Limit-NightlyCloseText -Text $entry.Text -Max $PromptMax)))
            }
            continue
        }
        if (-not $started) {
            continue
        }
        if ($entry.Kind -eq 'text') {
            $closing = $entry.Text
            continue
        }
        [void]$text.AppendLine(('  - action {0} {1}' -f $time, (Limit-NightlyCloseText -Text $entry.Text -Max $ActionMax)))
    }
    if ($closing) {
        [void]$text.AppendLine(('  - session answered: {0}' -f (Limit-NightlyCloseText -Text $closing -Max $AnswerMax)))
    }
    if ($Session.Files.Count -gt 0) {
        $shown = @($Session.Files | Select-Object -First 25)
        $more = if ($Session.Files.Count -gt 25) { ' (+{0} more)' -f ($Session.Files.Count - 25) } else { '' }
        [void]$text.AppendLine(('- files written: {0}{1}' -f ($shown -join ', '), $more))
    }
    return $text.ToString()
}

function Get-NightlyCloseSessionDigest {
    param([Parameter(Mandatory)]$Session)

    foreach ($limits in @(@(600, 700, 300), @(400, 350, 200), @(300, 160, 140))) {
        $digest = Format-NightlyCloseSession -Session $Session -PromptMax $limits[0] -AnswerMax $limits[1] -ActionMax $limits[2]
        if ($digest.Length -le $script:SessionDigestChars) {
            return $digest
        }
    }
    return $digest.Substring(0, $script:SessionDigestChars) + "`n- [this session's digest was cut at $($script:SessionDigestChars) characters even at its tightest setting; the transcript holds the rest]`n"
}

function Get-NightlyCloseExcludedRoots {
    param([string]$Root = $script:DefaultHome)

    $roots = [Collections.Generic.List[string]]::new()
    $roots.Add((Join-Path $env:USERPROFILE 'rocky'))
    $registry = (Get-NightlyClosePaths -Root $Root).Skunkworks
    if (Test-Path -LiteralPath $registry) {
        foreach ($match in [regex]::Matches((Get-Content -Raw -LiteralPath $registry), '`([A-Za-z]:\\[^`]+)`')) {
            $roots.Add($match.Groups[1].Value.TrimEnd('\'))
        }
    }
    return $roots
}

function Get-NightlyCloseSessions {
    param(
        [Parameter(Mandatory)][datetime]$StartUtc,
        [Parameter(Mandatory)][datetime]$EndUtc,
        [string]$Root = $script:DefaultHome,
        [string]$ProjectsRoot = $script:ProjectsRoot
    )

    $sessions = [Collections.Generic.List[object]]::new()
    if (-not (Test-Path -LiteralPath $ProjectsRoot)) {
        return $sessions
    }
    $excluded = Get-NightlyCloseExcludedRoots -Root $Root
    foreach ($project in Get-ChildItem -LiteralPath $ProjectsRoot -Directory) {
        foreach ($file in Get-ChildItem -LiteralPath $project.FullName -Filter '*.jsonl' -File) {
            if ($file.LastWriteTimeUtc -lt $StartUtc -or $file.CreationTimeUtc -ge $EndUtc) {
                continue
            }
            try {
                $session = Read-NightlyCloseTranscript -Path $file.FullName -StartUtc $StartUtc -EndUtc $EndUtc
            } catch {
                Write-Warning "transcript skipped ($($file.Name)): $($_.Exception.Message)"
                continue
            }
            if ($session.Prompts -eq 0) {
                continue
            }
            $skip = $false
            foreach ($prefix in $excluded) {
                if ($session.Cwd -and $session.Cwd.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
                    $skip = $true
                    break
                }
            }
            if (-not $skip) {
                $sessions.Add($session)
            }
        }
    }
    return @($sessions | Sort-Object FirstPromptUtc)
}

function Test-NightlyCloseActive {
    param(
        [int]$Minutes = $script:ActiveMinutes,
        [string]$ProjectsRoot = $script:ProjectsRoot
    )

    $result = [pscustomobject]@{ Active = $false; Title = $null; At = $null }
    if (-not (Test-Path -LiteralPath $ProjectsRoot)) {
        return $result
    }
    $now = [datetime]::UtcNow
    $cutoff = $now.AddMinutes(-$Minutes)
    foreach ($project in Get-ChildItem -LiteralPath $ProjectsRoot -Directory) {
        foreach ($file in Get-ChildItem -LiteralPath $project.FullName -Filter '*.jsonl' -File) {
            if ($file.LastWriteTimeUtc -lt $cutoff) {
                continue
            }
            try {
                $session = Read-NightlyCloseTranscript -Path $file.FullName -StartUtc $cutoff -EndUtc $now.AddMinutes(5)
            } catch {
                continue
            }
            if ($session.Prompts -gt 0 -and ($null -eq $result.At -or $session.LastPromptUtc -gt $result.At)) {
                $result.Active = $true
                $result.Title = if ($session.Title) { $session.Title } else { $session.SessionId.Substring(0, 8) }
                $result.At = $session.LastPromptUtc
            }
        }
    }
    return $result
}

function Get-NightlyCloseJira {
    param(
        [Parameter(Mandatory)]$Window,
        [Nullable[datetime]]$SinceUtc,
        [string]$Root = $script:DefaultHome
    )

    $paths = Get-NightlyClosePaths -Root $Root
    $result = [pscustomobject]@{ Lines = [Collections.Generic.List[string]]::new(); Moves = 0; ByTravis = 0; Note = $null }
    $token = Get-NightlyCloseEnvValue -Path $paths.Env -Name 'ATLASSIAN_API_TOKEN'
    $user = Get-NightlyCloseEnvValue -Path $paths.Env -Name 'ATLASSIAN_USER'
    $site = Get-NightlyCloseEnvValue -Path $paths.Env -Name 'ATLASSIAN_SITE'
    if (-not $site) {
        $site = $script:DefaultJiraSite
    }
    if (-not $site) {
        $result.Note = 'Jira was NOT read: no Jira site. Set ATLASSIAN_SITE in .env or settings.NightlyClose.jiraSite in machine.json.'
        return $result
    }
    if (-not $token -or -not $user) {
        $result.Note = 'Jira was NOT read: ATLASSIAN_USER or ATLASSIAN_API_TOKEN is missing from .env.'
        return $result
    }
    $me = (& git -C $paths.Home config user.name 2>$null)
    $startUtc = if ($SinceUtc -and $SinceUtc -gt $Window.StartUtc) { $SinceUtc } else { $Window.StartUtc }
    $headers = @{
        Authorization = 'Basic ' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(('{0}:{1}' -f $user, $token)))
        Accept = 'application/json'
    }
    $scope = 'assignee = currentUser() OR reporter = currentUser()'
    if ($script:JiraProject) {
        $scope = "project = $($script:JiraProject) OR $scope"
    }
    $jql = 'status changed DURING ("{0} 00:00","{0} 23:59") AND ({1}) ORDER BY key ASC' -f $Window.Date, $scope
    $pageToken = $null
    try {
        for ($page = 0; $page -lt 4; $page++) {
            $body = @{ jql = $jql; maxResults = 100; fields = @('summary', 'status', 'assignee'); expand = 'changelog' }
            if ($pageToken) {
                $body.nextPageToken = $pageToken
            }
            $response = Invoke-RestMethod -Method Post -Uri ($site.TrimEnd('/') + '/rest/api/3/search/jql') -Headers $headers -ContentType 'application/json' -Body ($body | ConvertTo-Json -Depth 5) -TimeoutSec 60
            foreach ($issue in @($response.issues)) {
                $assignee = if ($issue.fields.assignee) { $issue.fields.assignee.displayName } else { 'unassigned' }
                $moves = [Collections.Generic.List[string]]::new()
                foreach ($history in @($issue.changelog.histories)) {
                    $when = ConvertTo-NightlyCloseUtc -Value $history.created
                    if ($when -lt $startUtc -or $when -ge $Window.EndUtc) {
                        continue
                    }
                    foreach ($item in @($history.items)) {
                        if ($item.field -ne 'status') {
                            continue
                        }
                        $moves.Add(('{0} -> {1} at {2} MT by {3}' -f $item.fromString, $item.toString, (ConvertTo-NightlyCloseLocal -Utc $when).ToString('HH:mm'), $history.author.displayName))
                        $result.Moves++
                        if ($me -and $history.author.displayName -eq $me) {
                            $result.ByTravis++
                        }
                    }
                }
                if ($moves.Count -eq 0) {
                    continue
                }
                $result.Lines.Add(('- {0} ({1}); assignee {2}; now {3}; {4}' -f $issue.key, (Limit-NightlyCloseText -Text $issue.fields.summary -Max 110), $assignee, $issue.fields.status.name, ($moves -join '; ')))
            }
            $pageToken = $response.nextPageToken
            if (-not $pageToken) {
                break
            }
        }
    } catch {
        $result.Note = 'Jira read FAILED: ' + (Limit-NightlyCloseText -Text $_.Exception.Message -Max 200)
    }
    return $result
}

function Get-NightlyCloseGitHub {
    param([Parameter(Mandatory)]$Window)

    $result = [pscustomobject]@{ Lines = [Collections.Generic.List[string]]::new(); Count = 0; Note = $null }
    if (-not $script:GitHubOwner) {
        $result.Note = 'GitHub was NOT read: no settings.NightlyClose.gitHubOwner in machine.json.'
        return $result
    }
    if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
        $result.Note = 'GitHub was NOT read: gh is not on PATH.'
        return $result
    }
    $range = '{0}..{1}' -f $Window.StartUtc.ToString('yyyy-MM-dd'), $Window.EndUtc.ToString('yyyy-MM-dd')
    $fields = 'number,title,repository,state,isDraft,url,updatedAt,createdAt,closedAt'
    $queries = [ordered]@{
        'authored, updated' = @('--author', '@me', '--updated', $range)
        'authored, created' = @('--author', '@me', '--created', $range)
        'authored, merged' = @('--author', '@me', '--merged-at', $range)
        'reviewed by Travis, updated' = @('--reviewed-by', '@me', '--updated', $range)
    }
    $seen = @{}
    foreach ($label in $queries.Keys) {
        $arguments = @('search', 'prs', '--owner', $script:GitHubOwner) + $queries[$label] + @('--limit', '40', '--json', $fields)
        $raw = & gh @arguments 2>&1
        if ($LASTEXITCODE -ne 0) {
            $result.Note = 'GitHub read FAILED ({0}): {1}' -f $label, (Limit-NightlyCloseText -Text ($raw | Out-String) -Max 200)
            continue
        }
        foreach ($pull in @(($raw | Out-String) | ConvertFrom-Json)) {
            $inDay = $false
            foreach ($moment in @($pull.updatedAt, $pull.createdAt, $pull.closedAt)) {
                if (-not $moment) {
                    continue
                }
                $momentUtc = ConvertTo-NightlyCloseUtc -Value $moment
                if ($momentUtc -ge $Window.StartUtc -and $momentUtc -lt $Window.EndUtc) {
                    $inDay = $true
                    break
                }
            }
            if (-not $inDay) {
                continue
            }
            $key = '{0}#{1}' -f $pull.repository.name, $pull.number
            if ($seen.ContainsKey($key)) {
                $seen[$key].Tags += $label
                continue
            }
            $seen[$key] = [pscustomobject]@{ Pull = $pull; Tags = @($label) }
        }
    }
    foreach ($key in ($seen.Keys | Sort-Object)) {
        $pull = $seen[$key].Pull
        $state = if ($pull.isDraft) { 'draft' } else { [string]$pull.state }
        $result.Lines.Add(('- {0}: {1}; {2}; last updated {3} MT; {4}; {5}' -f $key, (Limit-NightlyCloseText -Text $pull.title -Max 120), $state, (ConvertTo-NightlyCloseLocal -Utc (ConvertTo-NightlyCloseUtc -Value $pull.updatedAt)).ToString('MM/dd HH:mm'), ($seen[$key].Tags -join ' + '), $pull.url))
        $result.Count++
    }
    return $result
}

function Get-NightlyCloseLocalLines {
    param(
        [Parameter(Mandatory)]$Window,
        [string]$Root = $script:DefaultHome
    )

    $paths = Get-NightlyClosePaths -Root $Root
    $result = [pscustomobject]@{
        Loops = [Collections.Generic.List[string]]::new()
        Dispatcher = [Collections.Generic.List[string]]::new()
        Commits = [Collections.Generic.List[string]]::new()
    }
    if (Get-Command loops -ErrorAction SilentlyContinue) {
        foreach ($line in @(& loops log --limit 600 2>$null)) {
            if ($line -like "$($Window.Date) *" -and $line -notmatch '\snag\s+nagged\s') {
                $result.Loops.Add('- ' + (Limit-NightlyCloseText -Text $line -Max 260))
            }
        }
    }
    if (Test-Path -LiteralPath $paths.DispatcherLog) {
        foreach ($line in [IO.File]::ReadLines($paths.DispatcherLog)) {
            if ($line -like "- $($Window.Date) *" -and $line -notmatch ' cycle (ok|quiet|paused|degraded)' -and $line -notmatch ' dry-?run ') {
                $result.Dispatcher.Add((Limit-NightlyCloseText -Text $line -Max 300))
            }
        }
    }
    $since = '{0} 00:00:00' -f $Window.Date
    $until = '{0} 23:59:59' -f $Window.Date
    foreach ($line in @(& git -C $paths.Home log --since=$since --until=$until --date=format:%H:%M --format='%h %ad %s' 2>$null)) {
        if ($line) {
            $result.Commits.Add('- ' + $line)
        }
    }
    return $result
}

function New-NightlyCloseEvidence {
    param(
        [Parameter(Mandatory)][string]$Date,
        [Nullable[datetime]]$SinceUtc,
        [string]$Root = $script:DefaultHome,
        [string]$ProjectsRoot = $script:ProjectsRoot
    )

    $paths = Get-NightlyClosePaths -Root $Root
    $window = Get-NightlyCloseDayWindow -Date $Date
    $startUtc = if ($SinceUtc -and $SinceUtc -gt $window.StartUtc) { $SinceUtc } else { $window.StartUtc }
    $sessions = @(Get-NightlyCloseSessions -StartUtc $startUtc -EndUtc $window.EndUtc -Root $Root -ProjectsRoot $ProjectsRoot)
    $jira = Get-NightlyCloseJira -Window $window -SinceUtc $SinceUtc -Root $Root
    $github = Get-NightlyCloseGitHub -Window $window
    $local = Get-NightlyCloseLocalLines -Window $window -Root $Root

    $text = [Text.StringBuilder]::new()
    [void]$text.AppendLine(('# Nightly close evidence: {0} ({1})' -f $Date, $window.Weekday))
    [void]$text.AppendLine()
    [void]$text.AppendLine(('Collected {0} MT by the NightlyClose module. Every time below is Mountain time.' -f (Get-NightlyCloseNow).ToString('yyyy-MM-dd HH:mm')))
    if ($SinceUtc -and $SinceUtc -gt $window.StartUtc) {
        [void]$text.AppendLine(('ADDENDUM: sessions and Jira moves are limited to activity after {0} MT, when this day was first closed.' -f (ConvertTo-NightlyCloseLocal -Utc $SinceUtc).ToString('HH:mm')))
    }
    [void]$text.AppendLine()
    [void]$text.AppendLine('## What was and was not read')
    [void]$text.AppendLine(('- Claude Code transcripts under `{0}`: {1} session(s) with a prompt typed by Travis in the window. Side-project folders are left out. Only prompts, the last thing the session said before the next prompt, and tool calls that change something are kept; tool output is not.' -f $ProjectsRoot, $sessions.Count))
    [void]$text.AppendLine(('- Jira: {0}' -f $(if ($jira.Note) { $jira.Note } else { "$($jira.Moves) status move(s), $($jira.ByTravis) made by Travis ($(if ($script:JiraProject) { "$($script:JiraProject) project, plus cards" } else { 'cards' }) Travis is assigned to or reported)." })))
    [void]$text.AppendLine(('- GitHub: {0}' -f $(if ($github.Note) { $github.Note } else { "$($github.Count) pull request(s) in $($script:GitHubOwner). The search goes by last update, so a pull request touched again after this date does not show." })))
    [void]$text.AppendLine('- NOT read: Slack, email, calendar, release and deployment tools, test environments, the memory server. A release shows only through a Jira status move or a session that ran it.')
    [void]$text.AppendLine()
    [void]$text.AppendLine('## Jira status moves')
    if ($jira.Lines.Count -eq 0) {
        [void]$text.AppendLine('- none found')
    }
    foreach ($line in $jira.Lines) {
        [void]$text.AppendLine($line)
    }
    [void]$text.AppendLine()
    [void]$text.AppendLine('## Pull requests')
    if ($github.Lines.Count -eq 0) {
        [void]$text.AppendLine('- none found')
    }
    foreach ($line in $github.Lines) {
        [void]$text.AppendLine($line)
    }
    [void]$text.AppendLine()
    [void]$text.AppendLine('## Loops changed (nag lines left out)')
    if ($local.Loops.Count -eq 0) {
        [void]$text.AppendLine('- none found')
    }
    foreach ($line in $local.Loops) {
        [void]$text.AppendLine($line)
    }
    [void]$text.AppendLine()
    [void]$text.AppendLine('## Dispatcher log (heartbeats left out)')
    if ($local.Dispatcher.Count -eq 0) {
        [void]$text.AppendLine('- none found')
    }
    foreach ($line in $local.Dispatcher) {
        [void]$text.AppendLine($line)
    }
    [void]$text.AppendLine()
    [void]$text.AppendLine('## Commits in the marvin repo')
    if ($local.Commits.Count -eq 0) {
        [void]$text.AppendLine('- none found')
    }
    foreach ($line in $local.Commits) {
        [void]$text.AppendLine($line)
    }
    [void]$text.AppendLine()
    [void]$text.AppendLine('## Sessions')
    if ($sessions.Count -eq 0) {
        [void]$text.AppendLine('- none found')
    }
    $dropped = 0
    foreach ($session in $sessions) {
        $digest = Get-NightlyCloseSessionDigest -Session $session
        if ($text.Length + $digest.Length -gt $script:EvidenceChars) {
            $dropped++
            continue
        }
        [void]$text.AppendLine($digest)
    }
    if ($dropped -gt 0) {
        [void]$text.AppendLine(('[{0} later session(s) were left out because the evidence reached {1} characters. Say so in the log.]' -f $dropped, $script:EvidenceChars))
    }

    if (-not (Test-Path -LiteralPath $paths.Evidence)) {
        New-Item -ItemType Directory -Path $paths.Evidence -Force | Out-Null
    }
    $suffix = if ($SinceUtc -and $SinceUtc -gt $window.StartUtc) { '-addendum' } else { '' }
    $file = Join-Path $paths.Evidence ('{0}{1}.md' -f $Date, $suffix)
    Set-Content -LiteralPath $file -Value $text.ToString() -Encoding utf8
    $lastPrompt = $null
    foreach ($session in $sessions) {
        if ($null -eq $lastPrompt -or $session.LastPromptUtc -gt $lastPrompt) {
            $lastPrompt = $session.LastPromptUtc
        }
    }
    return [pscustomobject]@{
        Date = $Date
        Path = $file
        Sessions = $sessions.Count
        JiraMoves = $jira.Moves
        JiraByTravis = $jira.ByTravis
        JiraNote = $jira.Note
        PullRequests = $github.Count
        Commits = $local.Commits.Count
        LastPromptUtc = $lastPrompt
        HasActivity = ($sessions.Count -gt 0 -or $jira.ByTravis -gt 0 -or $github.Count -gt 0 -or $local.Commits.Count -gt 0)
    }
}

function Get-NightlyCloseLogState {
    param([string]$Text)

    if (-not $Text -or -not $Text.Trim()) {
        return 'missing'
    }
    if ($Text -match '(?m)^## Summary\s*$') {
        return 'consolidated'
    }
    return 'raw'
}

function Merge-NightlyCloseLog {
    param(
        [string]$Original,
        [Parameter(Mandatory)][string]$Date,
        [string]$Summary,
        [Parameter(Mandatory)][string]$Evidence,
        [Parameter(Mandatory)][string]$Stamp
    )

    $newline = if ($Original -and $Original.Contains("`r`n")) { "`r`n" } else { "`n" }
    $block = "## Update: nightly close (written $Stamp MT, unattended)`n" + (($Evidence -replace "`r`n", "`n").Trim()) + "`n"
    $state = Get-NightlyCloseLogState -Text $Original
    $top = ($Summary -replace "`r`n", "`n").Trim()
    if ($state -ne 'consolidated' -and $top -notmatch '(?m)^## Summary\s*$') {
        throw 'The summary sections do not contain a "## Summary" heading.'
    }
    $source = if ($Original) { $Original -replace "`r`n", "`n" } else { '' }
    if ($state -eq 'missing') {
        $result = "# Session Log: $Date`n`n$top`n`n---`n`n## Detail`n`n$block"
    } elseif ($state -eq 'consolidated') {
        $result = $source.TrimEnd() + "`n`n" + $block
    } else {
        $header = [regex]::Match($source, '(?m)^# Session Log[^\n]*\n?')
        $rest = if ($header.Success) { $source.Remove($header.Index, $header.Length) } else { $source }
        $result = "# Session Log: $Date`n`n$top`n`n---`n`n## Detail`n`n" + $rest.Trim("`n") + "`n`n" + $block
    }
    if ($newline -eq "`r`n") {
        $result = $result -replace "`n", "`r`n"
    }
    return $result
}

function Test-NightlyCloseLinesKept {
    param(
        [string]$Original,
        [string]$Result
    )

    if (-not $Original) {
        return $true
    }
    $kept = [Collections.Generic.HashSet[string]]::new()
    foreach ($line in ($Result -split "\r?\n")) {
        [void]$kept.Add($line.TrimEnd())
    }
    foreach ($line in ($Original -split "\r?\n")) {
        $trimmed = $line.TrimEnd()
        if ($trimmed -and $trimmed -notmatch '^# Session Log' -and -not $kept.Contains($trimmed)) {
            return $false
        }
    }
    return $true
}

function Add-NightlyCloseDrift {
    param(
        [Parameter(Mandatory)][string]$Current,
        [Parameter(Mandatory)][string]$Date,
        [Parameter(Mandatory)][string]$Stamp,
        [Parameter(Mandatory)][string]$Paragraph,
        [int]$Keep = $script:DriftKeep
    )

    $newline = if ($Current.Contains("`r`n")) { "`r`n" } else { "`n" }
    $entry = '{0}{1}, written {2} MT (unattended; evidence only, nothing below was rewritten): {3}' -f $script:DriftPrefix, $Date, $Stamp, (($Paragraph -replace '\s+', ' ').Trim())
    $lines = [Collections.Generic.List[string]]::new()
    foreach ($line in ($Current -split "\r?\n")) {
        $lines.Add($line)
    }
    $at = -1
    for ($index = 0; $index -lt $lines.Count; $index++) {
        if ($lines[$index] -match '^# ') {
            $at = $index
            break
        }
    }
    $insertAt = $at + 1
    if ($at -ge 0 -and $insertAt -lt $lines.Count -and -not $lines[$insertAt].Trim()) {
        $insertAt++
    }
    $lines.Insert($insertAt, '')
    $lines.Insert($insertAt, $entry)
    $seen = 0
    for ($index = 0; $index -lt $lines.Count; $index++) {
        if (-not $lines[$index].StartsWith($script:DriftPrefix)) {
            continue
        }
        $seen++
        if ($seen -le $Keep) {
            continue
        }
        $lines.RemoveAt($index)
        if ($index -lt $lines.Count -and -not $lines[$index].Trim()) {
            $lines.RemoveAt($index)
        }
        $index--
    }
    return ($lines -join $newline)
}

function ConvertFrom-NightlyCloseOutput {
    param([string]$Text)

    $match = [regex]::Match([string]$Text, '(?s)===SUMMARY===\s*(.*?)\s*===EVIDENCE===\s*(.*?)\s*===DRIFT===\s*(.*?)\s*===PENDING===\s*(.*?)\s*===NOTES===\s*(.*?)\s*===END===')
    if (-not $match.Success) {
        return $null
    }
    $clean = {
        param($value)
        $trimmed = $value.Trim()
        if ($trimmed -match '^(NONE|none|None)\.?$') {
            return ''
        }
        return $trimmed
    }
    return [pscustomobject]@{
        Summary = & $clean $match.Groups[1].Value
        Evidence = & $clean $match.Groups[2].Value
        Drift = & $clean $match.Groups[3].Value
        Pending = & $clean $match.Groups[4].Value
        Notes = & $clean $match.Groups[5].Value
    }
}

function Invoke-NightlyCloseAgent {
    param(
        [Parameter(Mandatory)][string]$Prompt,
        [string]$Model = 'opus',
        [string]$Effort = 'medium',
        [double]$MaxBudgetUsd = 6.0,
        [int]$TimeoutMinutes = 25,
        [string]$Root = $script:DefaultHome
    )

    $command = Get-Command claude -ErrorAction SilentlyContinue
    $executable = if ($command) { $command.Source } else { Join-Path $env:USERPROFILE '.local\bin\claude.exe' }
    if (-not (Test-Path -LiteralPath $executable)) {
        return [pscustomobject]@{ Ok = $false; Text = $null; CostUsd = $null; Error = 'claude was not found' }
    }
    $start = [Diagnostics.ProcessStartInfo]::new($executable)
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardInput = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $start.WorkingDirectory = $Root
    $start.StandardInputEncoding = [Text.UTF8Encoding]::new($false)
    $start.StandardOutputEncoding = [Text.Encoding]::UTF8
    $start.StandardErrorEncoding = [Text.Encoding]::UTF8
    foreach ($name in $script:SessionVariables) {
        [void]$start.Environment.Remove($name)
    }
    $arguments = @(
        '-p'
        '--model', $Model
        '--effort', $Effort
        '--output-format', 'json'
        '--no-session-persistence'
        '--disable-slash-commands'
        '--restricted'
        '--strict-mcp-config'
        '--max-budget-usd', $MaxBudgetUsd.ToString('0.00', [cultureinfo]::InvariantCulture)
        '--tools', 'Read', 'Glob', 'Grep'
        '--allowedTools', 'Read', 'Glob', 'Grep'
    )
    foreach ($argument in $arguments) {
        $start.ArgumentList.Add($argument)
    }
    try {
        $process = [Diagnostics.Process]::Start($start)
    } catch {
        return [pscustomobject]@{ Ok = $false; Text = $null; CostUsd = $null; Error = "could not start claude: $($_.Exception.Message)" }
    }
    try {
        $output = $process.StandardOutput.ReadToEndAsync()
        $errors = $process.StandardError.ReadToEndAsync()
        $process.StandardInput.Write($Prompt)
        $process.StandardInput.Close()
        if (-not $process.WaitForExit($TimeoutMinutes * 60000)) {
            $process.Kill($true)
            return [pscustomobject]@{ Ok = $false; Text = $null; CostUsd = $null; Error = "timed out after $TimeoutMinutes minutes" }
        }
        $raw = $output.GetAwaiter().GetResult()
        $problem = $errors.GetAwaiter().GetResult()
        try {
            $parsed = $raw | ConvertFrom-Json
        } catch {
            return [pscustomobject]@{ Ok = $false; Text = $raw; CostUsd = $null; Error = ('claude did not return JSON (exit {0}): {1}' -f $process.ExitCode, (Limit-NightlyCloseText -Text ($problem + ' ' + $raw) -Max 300)) }
        }
        $failed = [bool]$parsed.is_error -or $process.ExitCode -ne 0
        return [pscustomobject]@{
            Ok = -not $failed
            Text = [string]$parsed.result
            CostUsd = $parsed.total_cost_usd
            Error = if ($failed) { 'claude reported an error (exit {0}): {1}' -f $process.ExitCode, (Limit-NightlyCloseText -Text ([string]$parsed.result + ' ' + $problem) -Max 300) } else { $null }
        }
    } finally {
        $process.Dispose()
    }
}

function Get-NightlyCloseTargets {
    param(
        [string]$Root = $script:DefaultHome,
        [string]$ProjectsRoot = $script:ProjectsRoot,
        [datetime]$Now = (Get-NightlyCloseNow)
    )

    $closed = Read-NightlyCloseClosed -Root $Root
    $last = if ($Now.Hour -ge $script:TodayFromHour) { $Now.Date } else { $Now.Date.AddDays(-1) }
    $targets = [Collections.Generic.List[object]]::new()
    for ($day = $Now.Date.AddDays(-$script:CatchUpDays); $day -le $last; $day = $day.AddDays(1)) {
        $date = $day.ToString('yyyy-MM-dd', [cultureinfo]::InvariantCulture)
        if (-not $closed.ContainsKey($date)) {
            $targets.Add([pscustomobject]@{ Date = $date; Mode = 'close'; SinceUtc = $null; IsToday = ($day -eq $Now.Date) })
            continue
        }
        $window = Get-NightlyCloseDayWindow -Date $date
        $closedUtc = [datetime]$closed[$date]
        if ($closedUtc -ge $window.EndUtc) {
            continue
        }
        $late = $false
        if (Test-Path -LiteralPath $ProjectsRoot) {
            foreach ($file in Get-ChildItem -LiteralPath $ProjectsRoot -Filter '*.jsonl' -File -Recurse -Depth 1) {
                if ($file.LastWriteTimeUtc -gt $closedUtc.AddMinutes(2) -and $file.CreationTimeUtc -lt $window.EndUtc) {
                    $late = $true
                    break
                }
            }
        }
        if ($late) {
            $targets.Add([pscustomobject]@{ Date = $date; Mode = 'addendum'; SinceUtc = $closedUtc; IsToday = ($day -eq $Now.Date) })
        }
    }
    $ordered = @($targets | Where-Object { $_.IsToday }) + @($targets | Where-Object { -not $_.IsToday })
    return $ordered
}

function Invoke-NightlyClose {
    [CmdletBinding()]
    param(
        [string]$Date,
        [switch]$Force,
        [switch]$DryRun,
        [switch]$NoCommit,
        [string]$Model = 'opus',
        [string]$Effort = 'medium',
        [string]$Root = $script:DefaultHome
    )

    $paths = Get-NightlyClosePaths -Root $Root
    foreach ($folder in @($paths.State, $paths.Evidence)) {
        if (-not (Test-Path -LiteralPath $folder)) {
            New-Item -ItemType Directory -Path $folder -Force | Out-Null
        }
    }
    $mutex = [Threading.Mutex]::new($false, 'marvin-nightly-close')
    if (-not $mutex.WaitOne(0)) {
        Write-NightlyCloseLog -Root $Root -Message 'skipped: another nightly close is running' | Out-Null
        $mutex.Dispose()
        return
    }
    $results = [Collections.Generic.List[object]]::new()
    try {
        if (-not (Test-Path -LiteralPath $paths.Prompt)) {
            Write-NightlyCloseLog -Root $Root -Message "failed: prompt file missing ($($paths.Prompt))" | Out-Null
            return
        }
        if ($Date) {
            $closed = Read-NightlyCloseClosed -Root $Root
            $now = Get-NightlyCloseNow
            if ($closed.ContainsKey($Date) -and -not $Force) {
                $targets = @([pscustomobject]@{ Date = $Date; Mode = 'addendum'; SinceUtc = [datetime]$closed[$Date]; IsToday = ($Date -eq $now.ToString('yyyy-MM-dd')) })
            } else {
                $targets = @([pscustomobject]@{ Date = $Date; Mode = 'close'; SinceUtc = $null; IsToday = ($Date -eq $now.ToString('yyyy-MM-dd')) })
            }
        } else {
            $targets = @(Get-NightlyCloseTargets -Root $Root)
        }
        $template = Get-Content -Raw -LiteralPath $paths.Prompt
        $changed = [Collections.Generic.List[string]]::new()
        $closedDates = [Collections.Generic.List[string]]::new()
        $ran = 0
        foreach ($target in $targets) {
            if ($ran -ge $script:MaxDatesPerRun) {
                break
            }
            if ($target.IsToday -and -not $Force) {
                $active = Test-NightlyCloseActive
                if ($active.Active) {
                    $line = Write-NightlyCloseLog -Root $Root -Message ('skipped {0}: Travis typed in "{1}" at {2} MT, inside the last {3} minutes' -f $target.Date, $active.Title, (ConvertTo-NightlyCloseLocal -Utc $active.At).ToString('HH:mm'), $script:ActiveMinutes)
                    $results.Add([pscustomobject]@{ Date = $target.Date; Outcome = 'skipped'; Detail = $line })
                    continue
                }
            }
            $evidence = New-NightlyCloseEvidence -Date $target.Date -SinceUtc $target.SinceUtc -Root $Root
            $sessionFile = Join-Path $paths.Sessions ($target.Date + '.md')
            $original = if (Test-Path -LiteralPath $sessionFile) { Get-Content -Raw -LiteralPath $sessionFile } else { '' }
            $state = Get-NightlyCloseLogState -Text $original
            $worth = if ($target.Mode -eq 'addendum') { $evidence.Sessions -gt 0 } else { $evidence.HasActivity -or $state -eq 'raw' }
            if (-not $worth -and -not $Force) {
                if ($target.Mode -eq 'close' -and -not $target.IsToday -and -not $DryRun) {
                    Set-NightlyCloseClosed -Date $target.Date -Utc ([datetime]::UtcNow) -Root $Root
                }
                continue
            }
            $ran++
            $window = Get-NightlyCloseDayWindow -Date $target.Date
            $prompt = $template
            $values = @{
                '{{DATE}}' = $target.Date
                '{{WEEKDAY}}' = $window.Weekday
                '{{MODE}}' = $target.Mode
                '{{LOG_STATE}}' = $state
                '{{LOG_PATH}}' = $sessionFile
                '{{EVIDENCE_PATH}}' = $evidence.Path
                '{{CURRENT_PATH}}' = $paths.Current
                '{{SKUNKWORKS_PATH}}' = $paths.Skunkworks
                '{{NOW}}' = (Get-NightlyCloseNow).ToString('yyyy-MM-dd HH:mm')
            }
            foreach ($key in $values.Keys) {
                $prompt = $prompt.Replace($key, [string]$values[$key])
            }
            $agent = Invoke-NightlyCloseAgent -Prompt $prompt -Model $Model -Effort $Effort -Root $Root
            $rawFile = Join-Path $paths.Evidence ($target.Date + '-output.txt')
            Set-Content -LiteralPath $rawFile -Value ([string]$agent.Text) -Encoding utf8
            if (-not $agent.Ok) {
                $line = Write-NightlyCloseLog -Root $Root -Message ('failed {0}: {1}' -f $target.Date, $agent.Error)
                $results.Add([pscustomobject]@{ Date = $target.Date; Outcome = 'failed'; Detail = $line })
                continue
            }
            $sections = ConvertFrom-NightlyCloseOutput -Text $agent.Text
            if ($null -eq $sections -or -not $sections.Evidence) {
                $line = Write-NightlyCloseLog -Root $Root -Message ('failed {0}: the answer did not have the expected sections; raw answer in {1}' -f $target.Date, $rawFile)
                $results.Add([pscustomobject]@{ Date = $target.Date; Outcome = 'failed'; Detail = $line })
                continue
            }
            $stamp = if ($target.IsToday) { (Get-NightlyCloseNow).ToString('HH:mm') } else { (Get-NightlyCloseNow).ToString('MM/dd HH:mm') }
            $fresh = if (Test-Path -LiteralPath $sessionFile) { Get-Content -Raw -LiteralPath $sessionFile } else { '' }
            try {
                $merged = Merge-NightlyCloseLog -Original $fresh -Date $target.Date -Summary $sections.Summary -Evidence $sections.Evidence -Stamp $stamp
            } catch {
                $line = Write-NightlyCloseLog -Root $Root -Message ('failed {0}: {1}; raw answer in {2}' -f $target.Date, $_.Exception.Message, $rawFile)
                $results.Add([pscustomobject]@{ Date = $target.Date; Outcome = 'failed'; Detail = $line })
                continue
            }
            if (-not (Test-NightlyCloseLinesKept -Original $fresh -Result $merged)) {
                $line = Write-NightlyCloseLog -Root $Root -Message ('failed {0}: the merged log would have dropped existing lines; nothing was written' -f $target.Date)
                $results.Add([pscustomobject]@{ Date = $target.Date; Outcome = 'failed'; Detail = $line })
                continue
            }
            if ($DryRun) {
                $preview = Join-Path $paths.Evidence ($target.Date + '-preview.md')
                $extra = "`n`n<!-- DRIFT -->`n$($sections.Drift)`n`n<!-- PENDING -->`n$($sections.Pending)`n`n<!-- NOTES -->`n$($sections.Notes)`n"
                Set-Content -LiteralPath $preview -Value ($merged + $extra) -Encoding utf8 -NoNewline
                $results.Add([pscustomobject]@{ Date = $target.Date; Outcome = 'preview'; Detail = $preview; CostUsd = $agent.CostUsd })
                continue
            }
            try {
                Set-Content -LiteralPath $sessionFile -Value $merged -Encoding utf8 -NoNewline -ErrorAction Stop
                $changed.Add($sessionFile)
                if ($sections.Drift -and (Test-Path -LiteralPath $paths.Current)) {
                    $current = Get-Content -Raw -LiteralPath $paths.Current
                    Set-Content -LiteralPath $paths.Current -Value (Add-NightlyCloseDrift -Current $current -Date $target.Date -Stamp $stamp -Paragraph $sections.Drift) -Encoding utf8 -NoNewline -ErrorAction Stop
                    if (-not $changed.Contains($paths.Current)) {
                        $changed.Add($paths.Current)
                    }
                }
                if ($sections.Pending) {
                    if (-not (Test-Path -LiteralPath $paths.Pending)) {
                        Set-Content -LiteralPath $paths.Pending -Value "# Nightly close: waiting on Travis`n`nProposals from unattended runs. Nothing here has been applied. ``/start`` shows this list; remove a section once it is handled.`n" -Encoding utf8 -ErrorAction Stop
                    }
                    Add-Content -LiteralPath $paths.Pending -Value ("`n## {0} (closed {1} {2} MT)`n{3}" -f $target.Date, (Get-NightlyCloseNow).ToString('MM/dd'), (Get-NightlyCloseNow).ToString('HH:mm'), $sections.Pending) -Encoding utf8 -ErrorAction Stop
                    if (-not $changed.Contains($paths.Pending)) {
                        $changed.Add($paths.Pending)
                    }
                }
                Set-NightlyCloseClosed -Date $target.Date -Utc ([datetime]::UtcNow) -Root $Root
                $closedDates.Add($target.Date)
            } catch {
                $line = Write-NightlyCloseLog -Root $Root -Message ('failed {0}: a file could not be written ({1}); the day is not marked closed and the raw answer is in {2}' -f $target.Date, $_.Exception.Message, $rawFile)
                $results.Add([pscustomobject]@{ Date = $target.Date; Outcome = 'failed'; Detail = $line })
                continue
            }
            $cost = if ($null -ne $agent.CostUsd) { '${0:0.00} at list price' -f [double]$agent.CostUsd } else { 'cost not reported' }
            $verb = if ($target.Mode -eq 'addendum') { 'addendum' } else { 'closed' }
            $line = Write-NightlyCloseLog -Root $Root -Message ('{0} {1}: {2} session(s), {3} Jira move(s), {4} pull request(s); log was {5}; {6}; {7}{8}' -f $verb, $target.Date, $evidence.Sessions, $evidence.JiraMoves, $evidence.PullRequests, $state, $cost, $(if ($evidence.JiraNote) { $evidence.JiraNote + ' ' } else { '' }), $sections.Notes)
            $results.Add([pscustomobject]@{ Date = $target.Date; Outcome = $verb; Detail = $line; CostUsd = $agent.CostUsd })
        }
        if ($ran -eq 0 -and $results.Count -eq 0) {
            Write-NightlyCloseLog -Root $Root -Message 'ran: nothing to close' | Out-Null
        }
        if ($changed.Count -gt 0 -and -not $NoCommit) {
            foreach ($file in @($paths.Log, $paths.Closed)) {
                if (Test-Path -LiteralPath $file) {
                    $changed.Add($file)
                }
            }
            $message = "Nightly close: $($closedDates -join ', ')`n`nUnattended run of the NightlyClose module. Text written by Claude ($Model) from the day's evidence.`n`nCo-Authored-By: Claude <noreply@anthropic.com>"
            $present = @($changed | Where-Object { Test-Path -LiteralPath $_ })
            $added = & git -C $paths.Home add -- $present 2>&1
            if ($LASTEXITCODE -ne 0) {
                Write-NightlyCloseLog -Root $Root -Message ('commit failed at git add: ' + (Limit-NightlyCloseText -Text ($added | Out-String) -Max 240)) | Out-Null
            } else {
                $committed = & git -C $paths.Home commit -q -m $message -- $present 2>&1
                if ($LASTEXITCODE -ne 0) {
                    Write-NightlyCloseLog -Root $Root -Message ('commit failed: ' + (Limit-NightlyCloseText -Text ($committed | Out-String) -Max 240)) | Out-Null
                } else {
                    Write-NightlyCloseLog -Root $Root -Message ('committed {0} ({1} file(s)); not pushed' -f (& git -C $paths.Home rev-parse --short HEAD), $present.Count) | Out-Null
                }
            }
        }
    } catch {
        Write-NightlyCloseLog -Root $Root -Message ('failed: ' + (Limit-NightlyCloseText -Text $_.Exception.Message -Max 300)) | Out-Null
        throw
    } finally {
        $mutex.ReleaseMutex()
        $mutex.Dispose()
    }
    return $results
}

function Get-NightlyCloseStatus {
    param([string]$Root = $script:DefaultHome)

    $paths = Get-NightlyClosePaths -Root $Root
    $lines = @(if (Test-Path -LiteralPath $paths.Log) { Get-Content -LiteralPath $paths.Log })
    $closed = Read-NightlyCloseClosed -Root $Root
    $lastGood = -1
    for ($index = $lines.Count - 1; $index -ge 0; $index--) {
        if ($lines[$index] -match '^- \S+ \S+ \S+ (closed|addendum|ran:|committed) ') {
            $lastGood = $index
            break
        }
    }
    $since = @($lines | Select-Object -Skip ($lastGood + 1))
    $pending = 0
    if (Test-Path -LiteralPath $paths.Pending) {
        $pending = @(Get-Content -LiteralPath $paths.Pending | Where-Object { $_ -match '^\s*- \[ \]' }).Count
    }
    $task = Get-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue
    $info = if ($task) { $task | Get-ScheduledTaskInfo } else { $null }
    return [pscustomobject]@{
        TaskRegistered = [bool]$task
        TaskState = if ($task) { [string]$task.State } else { $null }
        NextRun = if ($info) { $info.NextRunTime } else { $null }
        LastTaskResult = if ($info) { $info.LastTaskResult } else { $null }
        LastLine = if ($lines.Count -gt 0) { $lines[-1] } else { $null }
        LastClosedDate = if ($closed.Count -gt 0) { @($closed.Keys | Sort-Object)[-1] } else { $null }
        FailuresSinceLastGood = @($since | Where-Object { $_ -match ' (failed|commit failed)' })
        SkipsSinceLastGood = @($since | Where-Object { $_ -match ' skipped ' })
        PendingItems = $pending
        PendingPath = $paths.Pending
        LogPath = $paths.Log
    }
}

function Register-NightlyCloseTask {
    [CmdletBinding(SupportsShouldProcess)]
    param([string[]]$At = @('23:00', '23:40'))

    $shell = 'C:\Program Files\PowerShell\7\pwsh.exe'
    if (-not (Test-Path -LiteralPath $shell)) {
        $shell = (Get-Command pwsh).Source
    }
    $action = New-ScheduledTaskAction -Execute 'conhost.exe' -Argument ('--headless "{0}" -NoProfile -NonInteractive -Command "Import-Module NightlyClose; Invoke-NightlyClose | Out-Null"' -f $shell)
    $triggers = foreach ($time in $At) {
        New-ScheduledTaskTrigger -Weekly -DaysOfWeek Monday, Tuesday, Wednesday, Thursday, Friday -At $time
    }
    $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 55)
    $principal = New-ScheduledTaskPrincipal -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) -LogonType Interactive -RunLevel Limited
    if ($PSCmdlet.ShouldProcess($script:TaskName, 'Register scheduled task')) {
        Register-ScheduledTask -TaskName $script:TaskName -Action $action -Trigger $triggers -Settings $settings -Principal $principal -Description 'MARVIN nightly close: builds the day''s session log from evidence, consolidates it and commits. Posts nothing.' -Force | Out-Null
        return Get-ScheduledTask -TaskName $script:TaskName
    }
}

function Unregister-NightlyCloseTask {
    [CmdletBinding(SupportsShouldProcess)]
    param()

    if ($PSCmdlet.ShouldProcess($script:TaskName, 'Unregister scheduled task')) {
        Unregister-ScheduledTask -TaskName $script:TaskName -Confirm:$false
    }
}

Export-ModuleMember -Function Get-NightlyClosePaths, Write-NightlyCloseLog, New-NightlyCloseEvidence, Test-NightlyCloseActive, Get-NightlyCloseTargets, Merge-NightlyCloseLog, Test-NightlyCloseLinesKept, Add-NightlyCloseDrift, ConvertFrom-NightlyCloseOutput, Get-NightlyCloseLogState, Invoke-NightlyClose, Get-NightlyCloseStatus, Register-NightlyCloseTask, Unregister-NightlyCloseTask

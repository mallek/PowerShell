# One time per machine: move a checkout from before the module catalog onto it.
# A plain `git pull` is not enough. If any process has a module's DLL loaded, git
# cannot delete it, reports success anyway, and the leftover folder then blocks the
# link to the catalog's copy. Windows does allow renaming a loaded DLL, so this
# moves them out of the way first. See README for how to run and undo it.
#Requires -Version 7.0
param(
    [Parameter(Mandatory)][ValidateSet('desktop', 'work', 'cabinet')][string]$Role,
    [string]$Target = 'origin/master',
    [string]$RepoRoot = (Split-Path -Parent $PROFILE)
)

$ErrorActionPreference = 'Stop'

function Invoke-Git {
    $out = git -C $RepoRoot @args
    if ($LASTEXITCODE -ne 0) {
        throw "git $args failed"
    }
    return $out
}

if (Test-Path -LiteralPath (Join-Path $RepoRoot 'modules.json')) {
    throw "$RepoRoot is already on the catalog. Run Setup.ps1 instead."
}
if (Invoke-Git status --porcelain --untracked-files=no) {
    throw "There are uncommitted changes in $RepoRoot. Commit them first."
}
git -C $RepoRoot merge-base --is-ancestor HEAD $Target
if ($LASTEXITCODE -ne 0) {
    throw "$Target does not contain every local commit, so this needs a merge first. Nothing was changed."
}

Invoke-Git tag -f pre-catalog HEAD | Out-Null

# Kept inside .git: same drive, so a rename works, and out of git's sight.
$parked = Join-Path (Invoke-Git rev-parse --absolute-git-dir) 'pre-catalog-dlls'
New-Item -ItemType Directory -Path $parked -Force | Out-Null
$moved = @()
try {
    foreach ($file in @(Invoke-Git ls-files -- 'Modules/*.dll')) {
        $from = Join-Path $RepoRoot $file
        $to = Join-Path $parked "$([guid]::NewGuid()).dll"
        [System.IO.File]::Move($from, $to)
        $moved += @{ From = $from; To = $to }
    }
    Invoke-Git merge --ff-only $Target | Select-Object -Last 1
} catch {
    foreach ($item in $moved) {
        if ((Test-Path -LiteralPath (Split-Path -Parent $item.From)) -and -not (Test-Path -LiteralPath $item.From)) {
            [System.IO.File]::Move($item.To, $item.From)
        }
    }
    throw
}

& (Join-Path $RepoRoot 'Setup.ps1') -Role $Role
# A copy still in use stays behind; it is harmless there.
Remove-Item -LiteralPath $parked -Recurse -Force -ErrorAction SilentlyContinue
exit 0

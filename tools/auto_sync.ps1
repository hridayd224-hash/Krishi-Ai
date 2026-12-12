$ErrorActionPreference = 'Continue'

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$logPath = Join-Path $PSScriptRoot 'auto_sync.log'
$quietPeriodSeconds = 120

function Write-SyncLog {
    param([string]$Message)
    $line = '{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    Add-Content -LiteralPath $logPath -Value $line
}

function Invoke-GitLogged {
    param([string[]]$GitArguments)
    $output = & git -C $repoRoot @GitArguments 2>&1
    $exitCode = $LASTEXITCODE
    if ($output) {
        foreach ($line in $output) {
            Write-SyncLog ([string]$line)
        }
    }
    return $exitCode
}

function Test-IgnoredPath {
    param([string]$Path)
    return $Path -match '[\\/](\.git|build|\.dart_tool|\.pub-cache|venv)([\\/]|$)' -or
        $Path -match '[\\/]auto_sync\.log$'
}

$topLevel = & git -C $repoRoot rev-parse --show-toplevel 2>$null
if ($LASTEXITCODE -ne 0 -or [IO.Path]::GetFullPath($topLevel) -ne [IO.Path]::GetFullPath($repoRoot)) {
    Write-SyncLog 'Stopped: project folder is not the Git repository root.'
    exit 1
}

$remote = & git -C $repoRoot remote get-url origin 2>$null
if ($LASTEXITCODE -ne 0 -or -not $remote) {
    Write-SyncLog 'Stopped: Git remote origin is not configured.'
    exit 1
}

$watcher = [IO.FileSystemWatcher]::new($repoRoot)
$watcher.IncludeSubdirectories = $true
$watcher.Filter = '*'
$watcher.NotifyFilter = [IO.NotifyFilters]'FileName, DirectoryName, LastWrite, Size'
$watcher.EnableRaisingEvents = $true

$eventNames = @('Created', 'Changed', 'Deleted', 'Renamed')
foreach ($eventName in $eventNames) {
    Register-ObjectEvent -InputObject $watcher -EventName $eventName -SourceIdentifier "KrishiAI.AutoSync.$eventName" | Out-Null
}

$lastActivity = Get-Date
$lastHeartbeat = Get-Date
$pushPending = $true
Write-SyncLog "Watcher started for $repoRoot; syncing after $quietPeriodSeconds seconds without edits."

try {
    while ($true) {
        $eventRecord = Wait-Event -Timeout 10
        if ($eventRecord) {
            $changedPath = $eventRecord.SourceEventArgs.FullPath
            if ($changedPath -and -not (Test-IgnoredPath $changedPath)) {
                $lastActivity = Get-Date
                Write-SyncLog "Detected a project change: $changedPath"
            }
            Remove-Event -EventIdentifier $eventRecord.EventIdentifier -ErrorAction SilentlyContinue
        }

        if (((Get-Date) - $lastHeartbeat).TotalSeconds -ge 30) {
            $quietSeconds = [math]::Round(((Get-Date) - $lastActivity).TotalSeconds)
            Write-SyncLog "Watcher active; no edits seen for $quietSeconds seconds."
            $lastHeartbeat = Get-Date
        }

        if (((Get-Date) - $lastActivity).TotalSeconds -lt $quietPeriodSeconds) {
            continue
        }

        $status = & git -C $repoRoot status --porcelain --untracked-files=all 2>&1
        if ($LASTEXITCODE -ne 0) {
            Write-SyncLog "Could not read Git status: $status"
            $lastActivity = Get-Date
            continue
        }

        if ($status) {
            $stageExitCode = Invoke-GitLogged @('add', '-A')
            if ($stageExitCode -ne 0) {
                Write-SyncLog 'Could not stage changes; will retry.'
                $lastActivity = Get-Date
                continue
            }

            & git -C $repoRoot diff --cached --quiet
            if ($LASTEXITCODE -eq 1) {
                $message = 'Auto-sync: ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
                $commitExitCode = Invoke-GitLogged @('commit', '-m', $message)
                if ($commitExitCode -ne 0) {
                    Write-SyncLog 'Could not create commit; will retry.'
                    $lastActivity = Get-Date
                    continue
                }
                $pushPending = $true
            }
        }

        if ($pushPending) {
            Write-SyncLog 'Pushing changes to GitHub.'
            $pushExitCode = Invoke-GitLogged @('push', 'origin', 'HEAD')
            if ($pushExitCode -eq 0) {
                Write-SyncLog 'Push completed.'
                $pushPending = $false
            } else {
                Write-SyncLog 'Push failed; will retry after the quiet period.'
            }
        }

        $lastActivity = Get-Date
    }
}
finally {
    $watcher.EnableRaisingEvents = $false
    $watcher.Dispose()
    foreach ($eventName in $eventNames) {
        Unregister-Event -SourceIdentifier "KrishiAI.AutoSync.$eventName" -ErrorAction SilentlyContinue
    }
}




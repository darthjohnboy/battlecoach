#Requires -Version 3.0
<#
.SYNOPSIS
    Uploads queued BattleCoach fights to the checklist charts page.

.DESCRIPTION
    BattleCoach queues fight JSON in data\upload_queue\ at fight end
    (auto-upload, fights 45s+ by default) or on //coach upload, then
    launches start_upload.vbs, which runs this script hidden. This
    script POSTs each queued fight to the same Google Apps Script
    receiver the XIchecklist compare page uses; the receiver checks
    your private player key server-side and stores the fight for the
    charts page. Sent files move to data\upload_queue\_sent\.
    The last result is written to data\upload_status.txt
    (//coach upload status in game).

    Settings live in data\upload_config.json:
      player              your character name
      url                 Apps Script /exec URL
      key                 your private player key (optional if
                          xichecklist_config below is set)
      helper_auto_update  true (default) lets this helper update
                          itself from GitHub (see below); set it
                          to false to opt out and update by hand
      xichecklist_config  path to Sync-XIchecklist.config.json;
                          the key is read from there so it lives in
                          one place only. Multibox: each fight is
                          stamped with the character who recorded it
                          and uploaded under THAT character with
                          Characters.<name>.key; the config player
                          above is only the fallback for old fights
                          with no stamp (PlayerKey / key).

    The key is never printed and never leaves this PC except in the
    POST to Google. Keep upload_config.json private.

    Self-update: at most once a day, before uploading, this helper
    checks GitHub (raw file in darthjohnboy/battlecoach) for a
    newer helper version. A download is only installed if it has
    a newer version marker, a sane size, and parses as valid
    PowerShell; the current script is kept beside it as
    Upload-BattleCoach.ps1.bak, then the helper restarts itself
    once with the new version and carries on uploading. Any
    failure (offline, bad download, swap refused) just skips the
    update and uploads with the current version - an update
    problem never blocks an upload. Opt out with
    "helper_auto_update": false in data\upload_config.json, or
    run with -NoSelfUpdate. -DryRun reports a newer helper but
    never installs it. Note: helpers older than 1.12.0 do not
    have this, so that first step up is still a manual download.

    Test without sending anything:
        .\Upload-BattleCoach.ps1 -DryRun
#>
[CmdletBinding()]
param([switch]$DryRun, [switch]$NoSelfUpdate)

# Helper version marker. Self-update only installs a download
# whose marker is strictly newer than this, so bump this line in
# every release that changes this script (it tracks the addon
# version). Keep the exact '$script:HelperVersion = 'x.y.z''
# shape - the updater regex-matches it in the downloaded file.
$script:HelperVersion = '1.12.2'
$script:HelperUpdateUrl = 'https://raw.githubusercontent.com/' +
    'darthjohnboy/battlecoach/main/battlecoach/Upload-BattleCoach.ps1'
# Captured at script scope: inside a function $MyInvocation
# describes the function call, not this file.
$script:SelfPath = $MyInvocation.MyCommand.Path

$ErrorActionPreference = 'Stop'
$scriptDir = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($scriptDir)) {
    $scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
}
$dataDir   = Join-Path $scriptDir 'data'
$queueDir  = Join-Path $dataDir 'upload_queue'
$sentDir   = Join-Path $queueDir '_sent'
$statusPath = Join-Path $dataDir 'upload_status.txt'
$configPath = Join-Path $dataDir 'upload_config.json'
$lockPath  = Join-Path $dataDir 'upload_lock.txt'

function Write-Status([string]$msg) {
    $stamp = Get-Date -Format 'yyyy-MM-dd HH:mm'
    try {
        Set-Content -LiteralPath $statusPath -Encoding UTF8 `
            -Value "$stamp $msg"
    } catch { }
    Write-Host $msg
}

# --- Helper self-update -------------------------------------------
# Returns $true only when a newer helper was verified, swapped in
# and this process should restart into it. Every failure path
# returns $false and the upload below runs with the current
# script, untouched. Nothing in here may throw out to the caller.
function Test-HelperUpdate([object]$cfg) {
    try {
        if ($NoSelfUpdate) { return $false }
        if ($env:BATTLECOACH_NO_HELPER_UPDATE -eq '1') { return $false }
        # Opt-out: "helper_auto_update": false (also off/no/0).
        $flag = $null
        if ($null -ne $cfg) {
            $prop = $cfg.PSObject.Properties |
                Where-Object { $_.Name -eq 'helper_auto_update' } |
                Select-Object -First 1
            if ($null -ne $prop) { $flag = $prop.Value }
        }
        if ($flag -is [bool] -and -not $flag) { return $false }
        if ($flag -is [string] -and
            $flag -match '^(?i:false|off|no|0)$') { return $false }
        if ($flag -is [int] -and $flag -eq 0) { return $false }

        $selfPath = $script:SelfPath
        if ([string]::IsNullOrWhiteSpace($selfPath)) {
            $selfPath = Join-Path $scriptDir 'Upload-BattleCoach.ps1'
        }
        if (-not (Test-Path -LiteralPath $selfPath)) { return $false }

        # Throttle: one check a day (stamp written before the
        # attempt, so failures back off too). -DryRun always
        # checks but never stamps or installs.
        $stampPath = Join-Path $dataDir 'helper_update_check.txt'
        if (-not $DryRun -and (Test-Path -LiteralPath $stampPath)) {
            $age = (Get-Date) -
                (Get-Item -LiteralPath $stampPath).LastWriteTime
            if ($age.TotalHours -lt 24) { return $false }
        }
        if (-not $DryRun) {
            try {
                if (-not (Test-Path -LiteralPath $dataDir)) {
                    New-Item -ItemType Directory -Path $dataDir |
                        Out-Null
                }
                Set-Content -LiteralPath $stampPath -Encoding ASCII `
                    -Value (Get-Date -Format 'yyyy-MM-dd HH:mm')
            } catch { }
        }

        # GitHub needs TLS 1.2; older Windows PowerShell may not
        # offer it by default.
        try {
            [Net.ServicePointManager]::SecurityProtocol =
                [Net.ServicePointManager]::SecurityProtocol -bor
                [Net.SecurityProtocolType]::Tls12
        } catch { }

        $tmpPath = $selfPath + '.new-' + $PID
        try {
            Invoke-WebRequest -Uri $script:HelperUpdateUrl `
                -UseBasicParsing -TimeoutSec 20 `
                -Headers @{ 'User-Agent' = 'BattleCoach-helper' } `
                -OutFile $tmpPath
        } catch {
            Write-Host "helper update check failed (offline?): $($_.Exception.Message)"
            return $false
        }

        try {
            # Verify before touching the live script: sane size,
            # newer version marker, expected content, and it must
            # parse as PowerShell with zero errors.
            $size = (Get-Item -LiteralPath $tmpPath).Length
            if ($size -lt 5120 -or $size -gt 524288) {
                Write-Host "helper update rejected: odd size $size"
                return $false
            }
            $text = Get-Content -LiteralPath $tmpPath -Raw `
                -Encoding UTF8
            $m = [regex]::Match($text,
                '\$script:HelperVersion\s*=\s*''(\d+\.\d+\.\d+)''')
            if (-not $m.Success) {
                Write-Host 'helper update rejected: no version marker'
                return $false
            }
            $remote = [version]$m.Groups[1].Value
            $local = [version]$script:HelperVersion
            if ($remote -le $local) { return $false }
            foreach ($needle in @('upload_queue', 'upload_status.txt',
                                  'helper_auto_update')) {
                if ($text.IndexOf($needle) -lt 0) {
                    Write-Host "helper update rejected: missing $needle"
                    return $false
                }
            }
            $tokens = $null; $parseErrors = $null
            [void][System.Management.Automation.Language.Parser]::ParseFile(
                $tmpPath, [ref]$tokens, [ref]$parseErrors)
            if ($null -ne $parseErrors -and $parseErrors.Count -gt 0) {
                Write-Host "helper update rejected: $($parseErrors[0].Message)"
                return $false
            }

            if ($DryRun) {
                Write-Host "helper update available: $local -> $remote (DryRun, not installed)"
                return $false
            }

            # Swap with rollback: keep the current script as .bak,
            # move the verified download into place, then re-read
            # the marker from the installed file. Any failure
            # restores .bak and uploads with the old helper.
            $bakPath = $selfPath + '.bak'
            Copy-Item -LiteralPath $selfPath -Destination $bakPath `
                -Force
            try {
                Move-Item -LiteralPath $tmpPath `
                    -Destination $selfPath -Force
                $installed = Get-Content -LiteralPath $selfPath `
                    -Raw -Encoding UTF8
                $im = [regex]::Match($installed,
                    '\$script:HelperVersion\s*=\s*''(\d+\.\d+\.\d+)''')
                if (-not $im.Success -or
                    [version]$im.Groups[1].Value -ne $remote) {
                    throw 'installed marker mismatch'
                }
            } catch {
                Write-Host "helper update swap failed, rolling back: $($_.Exception.Message)"
                try {
                    Copy-Item -LiteralPath $bakPath `
                        -Destination $selfPath -Force
                } catch { }
                return $false
            }
            Write-Host "helper updated $local -> $remote (old kept as Upload-BattleCoach.ps1.bak); restarting"
            return $true
        } finally {
            Remove-Item -LiteralPath $tmpPath -Force `
                -ErrorAction SilentlyContinue
        }
    } catch {
        Write-Host "helper update skipped: $($_.Exception.Message)"
        return $false
    }
}

# One uploader at a time (multibox clients queue into the same folder).
if (Test-Path -LiteralPath $lockPath) {
    $age = (Get-Date) - (Get-Item -LiteralPath $lockPath).LastWriteTime
    if ($age.TotalMinutes -lt 10) { exit 0 }
}
try { Set-Content -LiteralPath $lockPath -Value $PID -Encoding ASCII } catch { }

try {
    if (-not (Test-Path -LiteralPath $configPath)) {
        Write-Status 'upload not configured: data\upload_config.json missing'
        exit 1
    }
    $config = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 |
        ConvertFrom-Json
    # Self-update first (opt-out lives in this config). On a
    # verified swap, restart into the new helper once with
    # -NoSelfUpdate so it cannot loop, and exit with its code.
    # The upload lock must go first or the child would see its
    # own parent's fresh lock and exit without uploading.
    if (Test-HelperUpdate $config) {
        Remove-Item -LiteralPath $lockPath -Force `
            -ErrorAction SilentlyContinue
        $exe = $null
        try { $exe = (Get-Process -Id $PID).Path } catch { }
        if ([string]::IsNullOrWhiteSpace($exe)) {
            $exe = 'powershell.exe'
        }
        $selfPath = $script:SelfPath
        if ([string]::IsNullOrWhiteSpace($selfPath)) {
            $selfPath = Join-Path $scriptDir 'Upload-BattleCoach.ps1'
        }
        try {
            & $exe -NoProfile -ExecutionPolicy Bypass -File $selfPath `
                -NoSelfUpdate
            exit $LASTEXITCODE
        } catch {
            # Restart refused: fall through and upload with the
            # code already in memory; the new helper runs next time.
            Write-Host "helper restart failed, uploading anyway: $($_.Exception.Message)"
        }
    }
    $player = [string]$config.player
    $url = [string]$config.url
    if ([string]::IsNullOrWhiteSpace($player) -or
        [string]::IsNullOrWhiteSpace($url) -or
        $url -like '*RECEIVER-NOT-SET*') {
        Write-Status 'upload not configured: player/url missing in upload_config.json'
        exit 1
    }

    # Load the XIchecklist config once (keys for every character).
    $xi = $null
    if (-not [string]::IsNullOrWhiteSpace([string]$config.xichecklist_config) -and
        (Test-Path -LiteralPath ([string]$config.xichecklist_config))) {
        try {
            $xi = Get-Content -LiteralPath ([string]$config.xichecklist_config) `
                -Raw -Encoding UTF8 | ConvertFrom-Json
        } catch { $xi = $null }
    }
    # Key for one character: Characters.<name>.key first; the
    # config player may also use PlayerKey / config key. Any other
    # character with no configured key returns '' so the fight
    # fails loudly instead of uploading as the wrong person.
    function Get-KeyFor([string]$who) {
        if ($null -ne $xi -and $null -ne $xi.Characters) {
            $prop = $xi.Characters.PSObject.Properties |
                Where-Object { $_.Name -eq $who } | Select-Object -First 1
            if ($null -ne $prop) {
                if ($prop.Value -is [string] -and
                    -not [string]::IsNullOrWhiteSpace($prop.Value)) {
                    return [string]$prop.Value
                }
                if (-not [string]::IsNullOrWhiteSpace([string]$prop.Value.key)) {
                    return [string]$prop.Value.key
                }
            }
        }
        if ($who -eq $player) {
            if (-not [string]::IsNullOrWhiteSpace([string]$config.key) -and
                [string]$config.key -ne 'PASTE-YOUR-KEY-HERE') {
                return [string]$config.key
            }
            if ($null -ne $xi -and
                -not [string]::IsNullOrWhiteSpace([string]$xi.PlayerKey)) {
                return [string]$xi.PlayerKey
            }
        }
        return ''
    }

    if (-not (Test-Path -LiteralPath $queueDir)) {
        Write-Status 'upload queue empty'
        exit 0
    }
    $files = @(Get-ChildItem -LiteralPath $queueDir -Filter '*.json' -File |
        Sort-Object LastWriteTime)
    if ($files.Count -eq 0) {
        Write-Status 'upload queue empty'
        exit 0
    }
    if (-not (Test-Path -LiteralPath $sentDir)) {
        New-Item -ItemType Directory -Path $sentDir | Out-Null
    }

    $sent = 0; $failed = 0; $lastError = ''; $whoList = @()
    foreach ($file in $files) {
        try {
            $fight = Get-Content -LiteralPath $file.FullName -Raw `
                -Encoding UTF8 | ConvertFrom-Json
        } catch {
            $failed++; $lastError = "$($file.Name): bad JSON"
            continue
        }
        # Who recorded this fight? (v1.10.2 stamp; older queued
        # fights fall back to self_job name, then config player.)
        $who = [string]$fight.uploader
        if ([string]::IsNullOrWhiteSpace($who) -and $null -ne $fight.self_job) {
            $who = [string]$fight.self_job.name
        }
        if ([string]::IsNullOrWhiteSpace($who)) { $who = $player }
        $key = Get-KeyFor $who
        if ([string]::IsNullOrWhiteSpace($key)) {
            $failed++
            $lastError = "$($file.Name): no key configured for $who " +
                '(add Characters.' + $who + '.key to the XIchecklist config)'
            continue
        }
        if ($DryRun) {
            Write-Host "would upload $($file.Name) ($($fight.target), $($fight.duration)s) as $who"
            continue
        }
        $body = @{
            type   = 'battlecoach_fight'
            player = $who
            key    = $key
            fight  = $fight
        } | ConvertTo-Json -Depth 12 -Compress
        $ok = $false
        foreach ($attempt in 1..2) {
            try {
                $resp = Invoke-WebRequest -Uri $url -Method Post `
                    -ContentType 'application/json' -Body $body `
                    -UseBasicParsing -TimeoutSec 120
                $answer = $resp.Content | ConvertFrom-Json
                if ($answer.ok) { $ok = $true; break }
                $lastError = "$($file.Name): receiver said $($answer.error)"
                break  # a real answer (bad key etc.) - retrying won't help
            } catch {
                $lastError = "$($file.Name): $($_.Exception.Message)"
                if ($attempt -eq 1) { Start-Sleep -Seconds 5 }
            }
        }
        if ($ok) {
            Move-Item -LiteralPath $file.FullName `
                -Destination (Join-Path $sentDir $file.Name) -Force
            $sent++
            if ($whoList -notcontains $who) { $whoList += $who }
        } else {
            $failed++
        }
    }
    if ($DryRun) { exit 0 }
    if ($failed -eq 0) {
        Write-Status ("uploaded $sent fight(s) to checklist charts" +
            $(if ($whoList.Count) { " (for " + ($whoList -join ', ') + ")" } else { '' }))
    } else {
        Write-Status "uploaded $sent, failed $failed - $lastError"
    }
} finally {
    Remove-Item -LiteralPath $lockPath -Force -ErrorAction SilentlyContinue
}

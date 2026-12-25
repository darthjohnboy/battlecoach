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
      xichecklist_config  path to Sync-XIchecklist.config.json;
                          the key is read from there (PlayerKey, or
                          Characters.<player>.key) so it lives in
                          one place only

    The key is never printed and never leaves this PC except in the
    POST to Google. Keep upload_config.json private.

    Test without sending anything:
        .\Upload-BattleCoach.ps1 -DryRun
#>
[CmdletBinding()]
param([switch]$DryRun)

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
    $player = [string]$config.player
    $url = [string]$config.url
    if ([string]::IsNullOrWhiteSpace($player) -or
        [string]::IsNullOrWhiteSpace($url) -or
        $url -like '*RECEIVER-NOT-SET*') {
        Write-Status 'upload not configured: player/url missing in upload_config.json'
        exit 1
    }

    $key = [string]$config.key
    if ([string]::IsNullOrWhiteSpace($key) -and
        -not [string]::IsNullOrWhiteSpace([string]$config.xichecklist_config)) {
        $xi = Get-Content -LiteralPath ([string]$config.xichecklist_config) `
            -Raw -Encoding UTF8 | ConvertFrom-Json
        $key = [string]$xi.PlayerKey
        if ($null -ne $xi.Characters) {
            $prop = $xi.Characters.PSObject.Properties |
                Where-Object { $_.Name -eq $player } | Select-Object -First 1
            if ($null -ne $prop -and
                -not [string]::IsNullOrWhiteSpace([string]$prop.Value.key)) {
                $key = [string]$prop.Value.key
            }
        }
    }
    if ([string]::IsNullOrWhiteSpace($key) -or $key -eq 'PASTE-YOUR-KEY-HERE') {
        Write-Status 'upload not configured: no key in upload_config.json or XIchecklist config'
        exit 1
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

    $sent = 0; $failed = 0; $lastError = ''
    foreach ($file in $files) {
        try {
            $fight = Get-Content -LiteralPath $file.FullName -Raw `
                -Encoding UTF8 | ConvertFrom-Json
        } catch {
            $failed++; $lastError = "$($file.Name): bad JSON"
            continue
        }
        if ($DryRun) {
            Write-Host "would upload $($file.Name) ($($fight.target), $($fight.duration)s) as $player"
            continue
        }
        $body = @{
            type   = 'battlecoach_fight'
            player = $player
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
        } else {
            $failed++
        }
    }
    if ($DryRun) { exit 0 }
    if ($failed -eq 0) {
        Write-Status "uploaded $sent fight(s) to checklist charts"
    } else {
        Write-Status "uploaded $sent, failed $failed - $lastError"
    }
} finally {
    Remove-Item -LiteralPath $lockPath -Force -ErrorAction SilentlyContinue
}

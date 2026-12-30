#Requires -Version 3.0
<#
.SYNOPSIS
    Uploads queued VanaLogs fights to the VanaLogs site.

.DESCRIPTION
    VanaLogs queues fight JSON in data\upload_queue\ at fight end
    (auto-upload, fights 30s+ by default) or on //vana upload, then
    launches start_upload.vbs, which runs this script hidden. This
    script POSTs each queued fight to VanaLogs's own Google
    Apps Script receiver; the receiver checks your private player
    key server-side and stores the fight for the charts page.
    Sent files move to data\upload_queue\_sent\.
    The last result is written to data\upload_status.txt
    (//vana upload status in game).

    Settings live in VanaLogs's own data\upload_config.json
    (nothing is read from any XIchecklist config - a leftover
    xichecklist_config field is ignored; move the key(s) into
    this file as below and delete that line):
      player              your main character name (fallback for
                          old fights with no recorder stamp)
      keys                per-character upload keys, one entry
                          per character that uploads from this
                          PC, e.g.
                          "keys": { "YourName": "...",
                                    "YourAlt": "..." }
                          Multibox: each fight is stamped with
                          the character who recorded it and
                          uploaded under THAT character with
                          keys.<name>; a character with no entry
                          fails loudly instead of uploading as
                          the wrong person.
      key                 legacy single-character alternative to
                          keys: your private player key, used
                          only for the player above
      url                 the VanaLogs receiver Apps Script
                          /exec URL Darthjohnboy gives you with your key
      helper_auto_update  true (default) lets this helper update
                          itself from GitHub (see below); set it
                          to false to opt out and update by hand

    The key is never printed and never leaves this PC except in the
    POST to Google. Keep upload_config.json private.

    Self-update: at most once a day, before uploading, this helper
    checks GitHub (raw file in darthjohnboy/battlecoach, falling
    back to darthjohnboy/vanalogs after the repo rename - both
    names are tried and the newest helper wins) for a newer
    helper version. A download is only installed if it has
    a newer version marker, a sane size, and parses as valid
    PowerShell; the current script is kept beside it as
    Upload-VanaLogs.ps1.bak, then the helper restarts itself
    once with the new version and carries on uploading. Any
    failure (offline, bad download, swap refused) just skips the
    update and uploads with the current version - an update
    problem never blocks an upload. Opt out with
    "helper_auto_update": false in data\upload_config.json, or
    run with -NoSelfUpdate. -DryRun reports a newer helper but
    never installs it. Note: helpers older than 1.12.0 do not
    have this, so that first step up is still a manual download.

    Test without sending anything:
        .\Upload-VanaLogs.ps1 -DryRun
#>
[CmdletBinding()]
param([switch]$DryRun, [switch]$NoSelfUpdate)

# Helper version marker. Self-update only installs a download
# whose marker is strictly newer than this, so bump this line in
# every release that changes this script (it tracks the addon
# version). Keep the exact '$script:HelperVersion = 'x.y.z''
# shape - the updater regex-matches it in the downloaded file.
$script:HelperVersion = '1.13.5'
# Both repo names are tried (legacy first): self-update keeps
# working before and after the GitHub repo rename
# battlecoach -> vanalogs, redirect or no redirect.
$script:HelperUpdateUrls = @(
    'https://raw.githubusercontent.com/darthjohnboy/battlecoach/main/vanalogs/Upload-VanaLogs.ps1',
    'https://raw.githubusercontent.com/darthjohnboy/vanalogs/main/vanalogs/Upload-VanaLogs.ps1'
)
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
        if ($env:VANALOGS_NO_HELPER_UPDATE -eq '1' -or $env:BATTLECOACH_NO_HELPER_UPDATE -eq '1') { return $false }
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
            $selfPath = Join-Path $scriptDir 'Upload-VanaLogs.ps1'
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

        # Try every repo name (legacy battlecoach, then vanalogs)
        # and keep the newest verified helper. A download only
        # counts if it has a newer version marker, a sane size,
        # the expected content, and parses as valid PowerShell.
        $local = [version]$script:HelperVersion
        $bestTmp = $null
        $bestRemote = $null
        $lastErr = $null
        $candIndex = 0
        foreach ($updateUrl in $script:HelperUpdateUrls) {
            $candIndex++
            $candTmp = $selfPath + '.new-' + $PID + '-' + $candIndex
            try {
                Invoke-WebRequest -Uri $updateUrl `
                    -UseBasicParsing -TimeoutSec 20 `
                    -Headers @{ 'User-Agent' = 'VanaLogs-helper' } `
                    -OutFile $candTmp
            } catch {
                $lastErr = $_.Exception.Message
                Remove-Item -LiteralPath $candTmp -Force `
                    -ErrorAction SilentlyContinue
                continue
            }
            try {
                $size = (Get-Item -LiteralPath $candTmp).Length
                if ($size -lt 5120 -or $size -gt 524288) {
                    Write-Host "helper update rejected: odd size $size"
                    continue
                }
                $text = Get-Content -LiteralPath $candTmp -Raw `
                    -Encoding UTF8
                $m = [regex]::Match($text,
                    '\$script:HelperVersion\s*=\s*''(\d+\.\d+\.\d+)''')
                if (-not $m.Success) {
                    Write-Host 'helper update rejected: no version marker'
                    continue
                }
                $remote = [version]$m.Groups[1].Value
                if ($remote -le $local) { continue }
                if ($null -ne $bestRemote -and
                    $remote -le $bestRemote) { continue }
                $missing = $null
                foreach ($needle in @('upload_queue',
                                      'upload_status.txt',
                                      'helper_auto_update')) {
                    if ($text.IndexOf($needle) -lt 0) {
                        $missing = $needle
                    }
                }
                if ($null -ne $missing) {
                    Write-Host "helper update rejected: missing $missing"
                    continue
                }
                $tokens = $null; $parseErrors = $null
                [void][System.Management.Automation.Language.Parser]::ParseFile(
                    $candTmp, [ref]$tokens, [ref]$parseErrors)
                if ($null -ne $parseErrors -and
                    $parseErrors.Count -gt 0) {
                    Write-Host "helper update rejected: $($parseErrors[0].Message)"
                    continue
                }
                if ($null -ne $bestTmp) {
                    Remove-Item -LiteralPath $bestTmp -Force `
                        -ErrorAction SilentlyContinue
                }
                $bestTmp = $candTmp
                $bestRemote = $remote
                $candTmp = $null
            } finally {
                if ($null -ne $candTmp) {
                    Remove-Item -LiteralPath $candTmp -Force `
                        -ErrorAction SilentlyContinue
                }
            }
        }
        if ($null -eq $bestTmp) {
            if ($null -ne $lastErr) {
                Write-Host "helper update check failed (offline?): $lastErr"
            }
            return $false
        }
        $tmpPath = $bestTmp
        $remote = $bestRemote

        try {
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
            Write-Host "helper updated $local -> $remote (old kept as Upload-VanaLogs.ps1.bak); restarting"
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


# --- Config migration guard (v1.13.3) ------------------------------
# The Dec 29 bug: the standalone upload_config.json (own receiver
# url + keys) was lost in the battlecoach -> vanalogs folder
# rename and an old combined/legacy config landed in its place,
# so every upload failed with "no key configured". Before reading
# the config, score it against any copy still in the old folders
# (..\battlecoach\data, ..\battlecoach_old\data): a standalone
# config always wins and is never overwritten by a legacy one; a
# legacy/missing config here is repaired from a standalone old
# copy (legacy kept as upload_config.json.legacy.bak). Key values
# are never printed.
function Get-ConfigScore([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return -1 }
    try {
        $c = Get-Content -LiteralPath $path -Raw -Encoding UTF8 |
            ConvertFrom-Json
    } catch { return 0 }
    $url = [string]$c.url
    $hasUrl = (-not [string]::IsNullOrWhiteSpace($url) -and
        $url -notlike '*RECEIVER-NOT-SET*')
    $hasKey = $false
    if ($null -ne $c.keys) {
        foreach ($prop in $c.keys.PSObject.Properties) {
            if ($prop.Name -notin @('YourCharacterName',
                                    'YourAltName') -and
                $prop.Value -is [string] -and
                -not [string]::IsNullOrWhiteSpace(
                    [string]$prop.Value) -and
                ([string]$prop.Value) -notlike 'PASTE-*') {
                $hasKey = $true
            }
        }
    }
    if (-not [string]::IsNullOrWhiteSpace([string]$c.key) -and
        ([string]$c.key) -notlike 'PASTE-*') { $hasKey = $true }
    $legacy = -not [string]::IsNullOrWhiteSpace(
        [string]$c.xichecklist_config)
    if ($hasUrl -and $hasKey -and -not $legacy) { return 2 }
    if ($hasUrl -or $hasKey) { return 1 }
    return 0
}
function Repair-UploadConfig {
    try {
        $ownScore = Get-ConfigScore $configPath
        if ($ownScore -eq 2) { return }  # standalone: never touch
        $parent = Split-Path -Parent $scriptDir
        $best = $null; $bestScore = $ownScore
        foreach ($oldName in @('battlecoach', 'battlecoach_old')) {
            $candidate = Join-Path $parent `
                (Join-Path $oldName 'data\upload_config.json')
            $score = Get-ConfigScore $candidate
            if ($score -gt $bestScore) {
                $best = $candidate; $bestScore = $score
            }
        }
        if ($null -eq $best) { return }
        if (-not (Test-Path -LiteralPath $dataDir)) {
            New-Item -ItemType Directory -Path $dataDir | Out-Null
        }
        if (Test-Path -LiteralPath $configPath) {
            $bak = "$configPath.legacy.bak"
            if (Test-Path -LiteralPath $bak) {
                $bak = "$bak.$([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())"
            }
            Copy-Item -LiteralPath $configPath -Destination $bak
        }
        Copy-Item -LiteralPath $best -Destination $configPath -Force
        Write-Host ('note: restored standalone upload_config.json ' +
            'from the old battlecoach folder (legacy copy kept ' +
            'as upload_config.json.legacy.bak)')
    } catch {
        Write-Host "config repair skipped: $($_.Exception.Message)"
    }
}

# One uploader at a time (multibox clients queue into the same folder).
if (Test-Path -LiteralPath $lockPath) {
    $age = (Get-Date) - (Get-Item -LiteralPath $lockPath).LastWriteTime
    if ($age.TotalMinutes -lt 10) { exit 0 }
}
try { Set-Content -LiteralPath $lockPath -Value $PID -Encoding ASCII } catch { }

try {
    Repair-UploadConfig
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
            $selfPath = Join-Path $scriptDir 'Upload-VanaLogs.ps1'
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
    # Pre-decouple leftover: never read, just point at the fix.
    # (The addon shows the same steps in game once per load.)
    $legacyXi = -not [string]::IsNullOrWhiteSpace(
        [string]$config.xichecklist_config)
    if ($legacyXi) {
        Write-Host ('note: xichecklist_config in upload_config.json ' +
            'is no longer read - move your key(s) into "keys" ' +
            '({"CharacterName": "your key"}, one entry per ' +
            'character), set "url" to the new VanaLogs ' +
            'receiver url Darthjohnboy gives you, and remove the ' +
            'xichecklist_config line')
    }
    # A usable key is present, non-blank and not a placeholder
    # from upload_config.example.json (PASTE-...).
    function Test-UsableKey([string]$k) {
        return (-not [string]::IsNullOrWhiteSpace($k) -and
            $k -notlike 'PASTE-*')
    }
    # Key for one character: keys.<name> first; the config
    # player may also use the legacy single config key. Any
    # other character with no configured key returns '' so the
    # fight fails loudly instead of uploading as the wrong
    # person.
    function Get-KeyFor([string]$who) {
        if ($null -ne $config.keys) {
            $prop = $config.keys.PSObject.Properties |
                Where-Object { $_.Name -eq $who } |
                Select-Object -First 1
            if ($null -ne $prop -and $prop.Value -is [string] -and
                (Test-UsableKey ([string]$prop.Value))) {
                return [string]$prop.Value
            }
        }
        if ($who -eq $player -and
            (Test-UsableKey ([string]$config.key))) {
            return [string]$config.key
        }
        return ''
    }
    # url is always required. player is the fallback name for
    # unstamped fights; a keys-only config still works for
    # stamped fights, so player is only required when there is
    # no usable keys entry at all (legacy player/key setup).
    $hasKeysEntry = $false
    if ($null -ne $config.keys) {
        foreach ($prop in $config.keys.PSObject.Properties) {
            if ($prop.Name -notin @('YourCharacterName',
                                    'YourAltName') -and
                $prop.Value -is [string] -and
                (Test-UsableKey ([string]$prop.Value))) {
                $hasKeysEntry = $true
            }
        }
    }
    if ([string]::IsNullOrWhiteSpace($url) -or
        $url -like '*RECEIVER-NOT-SET*' -or
        (-not $hasKeysEntry -and
         ([string]::IsNullOrWhiteSpace($player) -or
          $player -eq 'YourCharacterName'))) {
        Write-Status ('upload not configured: set player, ' +
            '"keys": {"CharacterName": "your key"} and url ' +
            '(the VanaLogs receiver url Darthjohnboy gives you) ' +
            'in data\upload_config.json')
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

    $sent = 0; $failed = 0; $rejected = 0; $lastError = ''; $whoList = @()
    $rejectedDir = Join-Path $queueDir '_rejected'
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
                '(add "' + $who + '": "your key" to "keys" in ' +
                'data\upload_config.json)'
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
                # v1.13.5: a validation rejection will never pass on
                # retry - park it in _rejected instead of failing
                # every run forever. Bad key etc. stay queued.
                if ([string]$answer.error -like 'fight rejected:*') {
                    if (-not (Test-Path -LiteralPath $rejectedDir)) {
                        New-Item -ItemType Directory -Path $rejectedDir | Out-Null
                    }
                    Move-Item -LiteralPath $file.FullName `
                        -Destination (Join-Path $rejectedDir $file.Name) -Force
                    $rejected++
                    $lastError = "$($file.Name): $($answer.error) (moved to _rejected)"
                }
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
        } elseif (-not (Test-Path -LiteralPath $file.FullName)) {
            # moved to _rejected above; already counted there
        } else {
            $failed++
        }
    }
    if ($DryRun) { exit 0 }
    if ($failed -eq 0) {
        Write-Status ("uploaded $sent fight(s) to VanaLogs" +
            $(if ($whoList.Count) { " (for " + ($whoList -join ', ') + ")" } else { '' }))
    } else {
        Write-Status "uploaded $sent, failed $failed, rejected $rejected - $lastError"
    }
} finally {
    Remove-Item -LiteralPath $lockPath -Force -ErrorAction SilentlyContinue
}

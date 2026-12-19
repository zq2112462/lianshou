param(
  [Parameter(Mandatory = $true)][string]$MapFile,
  [string]$AppName = '',
  [string]$WorkDir = '',
  [switch]$Wait,
  [switch]$SkipAppCheck
)

# Safe data-directory migration: copy -> verify -> rename-keep -> junction -> verify.
# Any failure inside the switch stage rolls back. Source is never deleted.
# ASCII only: Windows PowerShell 5.1 breaks on non-ASCII scripts read as ANSI.

$ErrorActionPreference = 'Stop'
$enc = New-Object System.Text.UTF8Encoding($false)
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
if (-not $WorkDir) { $WorkDir = Split-Path -Parent $MapFile }
$logFile = Join-Path $WorkDir ('migrate_' + $stamp + '.log')
$log = New-Object System.Collections.Generic.List[string]
$lockFile = Join-Path $WorkDir 'migration.lock'
$doneFlag = Join-Path $WorkDir 'MIGRATION_DONE.flag'
$overall = 'FAILED'

function Flush-Log {
  $log | ForEach-Object { Write-Output $_ }
  [System.IO.File]::WriteAllLines($logFile, $log, $enc)
}

function Rollback([array]$doneList) {
  foreach ($m in $doneList) {
    try {
      $srcItem = $null
      if (Test-Path -LiteralPath $m.Src) { $srcItem = Get-Item -LiteralPath $m.Src -Force }
      if ($srcItem -and (($srcItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
        & cmd.exe /c rmdir "`"$($m.Src)`"" 2>&1 | Out-Null
        $log.Add('ROLLBACK removed junction: ' + $m.Src)
      }
      if ((Test-Path -LiteralPath $m.Src) -and -not (Test-Path -LiteralPath $m.Old)) {
        Rename-Item -LiteralPath $m.Src -NewName (Split-Path $m.Old -Leaf)
        $log.Add('ROLLBACK restored name: ' + $m.Src)
      }
    } catch {
      $log.Add('ROLLBACK ERROR for ' + $m.Src + ' | ' + $_.Exception.Message + '  >>> RESTORE MANUALLY: rename ' + $m.Old + ' back to ' + $m.Src)
    }
  }
}

try {
  $log.Add('SAFE MIGRATE START ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
  $log.Add('MapFile=' + $MapFile + ' AppName=' + $AppName + ' Wait=' + $Wait.IsPresent)

  # ---- guards: no double run, no re-run after success ----
  if (-not (Test-Path -LiteralPath $MapFile)) { throw ('Map file missing: ' + $MapFile) }
  if (Test-Path -LiteralPath $doneFlag) { throw 'Migration already completed before. Delete MIGRATION_DONE.flag only if you really want to re-run.' }
  if (Test-Path -LiteralPath $lockFile) { throw 'Another migration instance is running or died midway. Check logs in WorkDir; delete migration.lock only after confirming nothing runs.' }
  [System.IO.File]::WriteAllText($lockFile, (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + ' pid=' + $PID, $enc)
  $log.Add('GUARD OK: lock created')

  # ---- parse map: SRC|DST per line, # comments allowed ----
  $map = @()
  foreach ($line in [System.IO.File]::ReadAllLines($MapFile)) {
    $t = $line.Trim()
    if (-not $t -or $t.StartsWith('#')) { continue }
    $parts = $t -split '\|', 2
    if ($parts.Count -ne 2) { throw ('Bad map line (want SRC|DST): ' + $t) }
    $map += @{ Src = $parts[0].Trim(); Dst = $parts[1].Trim() }
  }
  if ($map.Count -eq 0) { throw 'Map file has no entries.' }
  $log.Add('MAP OK: ' + $map.Count + ' pair(s)')

  # ---- STEP 1: wait for app exit ----
  if ($Wait -and $AppName -and -not $SkipAppCheck) {
    $deadline = (Get-Date).AddMinutes(40)
    while (@(Get-Process -Name $AppName -ErrorAction SilentlyContinue).Count -gt 0) {
      if ((Get-Date) -gt $deadline) { throw 'Waited 40 min, app still running.' }
      Start-Sleep -Seconds 3
    }
    Start-Sleep -Seconds 8
    $log.Add('STEP1 OK: app exited')
  }
  if ($AppName -and -not $SkipAppCheck) {
    if (@(Get-Process -Name $AppName -ErrorAction SilentlyContinue).Count -gt 0) {
      throw ('App process still running: ' + $AppName + '. Exit it from the tray icon first.')
    }
  }
  $log.Add('STEP1 OK: process check passed')

  # ---- STEP 2: preflight ----
  $driveLetter = $null
  foreach ($m in $map) {
    if (Test-Path -LiteralPath $m.Dst) { throw ('Target already exists: ' + $m.Dst) }
    if (-not (Test-Path -LiteralPath $m.Src)) { throw ('Source missing: ' + $m.Src) }
    $i = Get-Item -LiteralPath $m.Src -Force
    if (($i.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { throw ('Source is already a link: ' + $m.Src) }
    $m['Old'] = $m.Src + '.old-' + $stamp
    $parent = Split-Path -Parent $m.Dst
    if ($parent -match '^([A-Za-z]):') { $driveLetter = $Matches[1] }
  }
  if ($driveLetter) {
    $free = (New-Object System.IO.DriveInfo($driveLetter)).AvailableFreeSpace
    $need = 0
    foreach ($m in $map) { $need += @(Get-ChildItem -LiteralPath $m.Src -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum }
    $need *= 2
    $log.Add('SPACE: free=' + [math]::Round($free/1GB,1) + ' GB need(approx 2x)=' + [math]::Round($need/1GB,1) + ' GB')
    if ($free -lt $need) { throw ('Target drive ' + $driveLetter + ': free space too small.') }
  }
  foreach ($m in $map) {
    $p = Split-Path -Parent $m.Dst
    if (-not (Test-Path -LiteralPath $p)) { New-Item -ItemType Directory -Path $p -Force | Out-Null }
  }
  $log.Add('STEP2 OK: preflight passed')

  # ---- STEP 3: copy (source untouched) ----
  foreach ($m in $map) {
    $rc = robocopy $m.Src $m.Dst /E /COPY:DAT /DCOPY:DAT /R:1 /W:1 /NFL /NDL /NJH /NJS
    $code = $LASTEXITCODE
    $log.Add('ROBOCOPY ' + $m.Src + ' exit=' + $code)
    if ($code -ge 8) {
      foreach ($mm in $map) { if (Test-Path -LiteralPath $mm.Dst) { Remove-Item -LiteralPath $mm.Dst -Recurse -Force } }
      throw ('Copy failed (robocopy ' + $code + '). Target copies removed, source untouched.')
    }
  }
  $log.Add('STEP3 OK: copies done')

  # ---- STEP 4: verify copy ----
  $spotList = @()
  foreach ($m in $map) {
    $s = @(Get-ChildItem -LiteralPath $m.Src -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum)
    $d = @(Get-ChildItem -LiteralPath $m.Dst -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum)
    $log.Add('VERIFY ' + $m.Src + ' srcFiles=' + $s.Count + ' srcBytes=' + $s.Sum + ' dstFiles=' + $d.Count + ' dstBytes=' + $d.Sum)
    if ($s.Count -ne $d.Count -or $s.Sum -ne $d.Sum) {
      foreach ($mm in $map) { if (Test-Path -LiteralPath $mm.Dst) { Remove-Item -LiteralPath $mm.Dst -Recurse -Force } }
      throw ('Verify mismatch for ' + $m.Src + '. Target copies removed, source untouched.')
    }
    $spotList += @(Get-ChildItem -LiteralPath $m.Src -Recurse -File -Force -ErrorAction SilentlyContinue | Sort-Object Length -Descending | Select-Object -First 3)
  }
  foreach ($f in $spotList) {
    foreach ($m in $map) {
      if ($f.FullName.StartsWith($m.Src, [System.StringComparison]::OrdinalIgnoreCase)) {
        $g = $m.Dst + $f.FullName.Substring($m.Src.Length)
        if (Test-Path -LiteralPath $g) {
          $h1 = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash
          $h2 = (Get-FileHash -LiteralPath $g -Algorithm SHA256).Hash
          if ($h1 -ne $h2) { throw ('Spot hash mismatch: ' + $f.FullName) }
          $log.Add('SPOT HASH OK: ' + $f.Name)
        }
        break
      }
    }
  }
  $log.Add('STEP4 OK: copy verified identical')

  # ---- STEP 5: switch (rollback-able) ----
  $doneList = @()
  $stage = ''
  try {
    foreach ($m in $map) {
      $stage = 'RENAME ' + $m.Src
      $ok = $false
      for ($try = 1; $try -le 5 -and -not $ok; $try++) {
        try { Rename-Item -LiteralPath $m.Src -NewName (Split-Path $m.Old -Leaf); $ok = $true }
        catch { Start-Sleep -Seconds 2 }
      }
      if (-not $ok) { throw ('Rename still locked after 5 tries: ' + $m.Src + ' . App not fully exited?') }
      $log.Add('RENAMED ' + $m.Src + ' -> ' + (Split-Path $m.Old -Leaf))
      $stage = 'JUNCTION ' + $m.Src
      New-Item -ItemType Junction -Path $m.Src -Target $m.Dst | Out-Null
      $log.Add('JUNCTION ' + $m.Src + ' -> ' + $m.Dst)
      $doneList += $m
    }
    foreach ($m in $map) {
      $i = Get-Item -LiteralPath $m.Src -Force
      if (($i.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -eq 0) { throw ('Not a junction: ' + $m.Src) }
      # write marker on TARGET side, read it back THROUGH the link (does not touch source dir)
      $tgt = Join-Path $m.Dst 'mig_jct_test.txt'
      [System.IO.File]::WriteAllText($tgt, 'ok', $enc)
      $via = Join-Path $m.Src 'mig_jct_test.txt'
      $got = [System.IO.File]::ReadAllText($via)
      if ($got -ne 'ok') { throw ('Read via link returned unexpected content for ' + $m.Src) }
      Remove-Item -LiteralPath $tgt -Force
      $log.Add('JUNCTION ROUNDTRIP OK: ' + $m.Src)
    }
    $log.Add('STEP5 OK: all junctions live')
  }
  catch {
    $log.Add('FAILURE during ' + $stage + ': ' + $_.Exception.Message)
    $log.Add('BEGIN ROLLBACK')
    Rollback $doneList
    $log.Add('ROLLBACK finished. Target copies KEPT (safe to delete later). Source restored to original paths.')
    throw
  }

  # ---- STEP 6: done ----
  [System.IO.File]::WriteAllText($doneFlag, 'DONE ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $enc)
  $log.Add('Old copies kept at *.old-' + $stamp + ' - move them to Recycle Bin later, after days of healthy use.')
  $overall = 'DONE'
}
catch {
  $log.Add('ERROR: ' + $_.Exception.Message)
}
finally {
  $log.Add('END ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + ' RESULT=' + $overall)
  Flush-Log
  try { Remove-Item -LiteralPath $lockFile -Force -ErrorAction SilentlyContinue } catch { }
  Write-Output ''
  Write-Output ('RESULT: ' + $overall + '  log=' + $logFile)
}

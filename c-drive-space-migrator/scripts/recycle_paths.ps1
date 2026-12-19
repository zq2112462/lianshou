param(
  [Parameter(Mandatory = $true)][string]$ListFile,
  [string]$ResultFile = ''
)

# Move listed paths to the Recycle Bin (never permanent delete).
# Refuses reparse points (junctions/links) so the live link is never touched.
# ASCII only.

$ErrorActionPreference = 'Continue'
$enc = New-Object System.Text.UTF8Encoding($false)
$log = New-Object System.Collections.Generic.List[string]
$log.Add('RECYCLE START ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))

if (-not (Test-Path -LiteralPath $ListFile)) { Write-Output ('List file missing: ' + $ListFile); exit 1 }

Add-Type -AssemblyName Microsoft.VisualBasic
$fail = 0
foreach ($line in [System.IO.File]::ReadAllLines($ListFile)) {
  $t = $line.Trim()
  if (-not $t -or $t.StartsWith('#')) { continue }
  if (-not (Test-Path -LiteralPath $t)) { $log.Add('SKIP (already gone): ' + $t); continue }
  $i = Get-Item -LiteralPath $t -Force
  if (($i.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
    $fail++
    $log.Add('REFUSED (is a link, refusing to delete): ' + $t)
    continue
  }
  try {
    if ($i.PSIsContainer) {
      [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory(
        $t,
        [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs,
        [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin,
        [Microsoft.VisualBasic.FileIO.UICancelOption]::ThrowException)
    } else {
      [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile(
        $t,
        [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs,
        [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin,
        [Microsoft.VisualBasic.FileIO.UICancelOption]::ThrowException)
    }
  } catch {
    $fail++
    $log.Add('FAIL: ' + $t + ' | ' + $_.Exception.Message)
    continue
  }
  if (Test-Path -LiteralPath $t) { $log.Add('STILL EXISTS: ' + $t); $fail++ }
  else { $log.Add('RECYCLED: ' + $t) }
}

foreach ($d in @('C', 'D')) {
  try {
    $free = (New-Object System.IO.DriveInfo($d)).AvailableFreeSpace
    $log.Add('Drive ' + $d + ' free now = ' + [math]::Round($free/1GB,1) + ' GB')
  } catch { }
}
$log.Add('END ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + ' RESULT=' + $(if ($fail -eq 0) { 'DONE' } else { 'PARTIAL, see FAIL lines' }))
$log | ForEach-Object { Write-Output $_ }
if ($ResultFile) { [System.IO.File]::WriteAllLines($ResultFile, $log, $enc) }
exit $fail

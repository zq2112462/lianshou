param(
  [Parameter(Mandatory = $true)][string]$MapFile
)

# Read-only post-migration verification: junction state + file counts + roundtrip.
# ASCII only.

$ErrorActionPreference = 'Continue'
$fail = 0

if (-not (Test-Path -LiteralPath $MapFile)) { Write-Output ('Map file missing: ' + $MapFile); exit 1 }

foreach ($line in [System.IO.File]::ReadAllLines($MapFile)) {
  $t = $line.Trim()
  if (-not $t -or $t.StartsWith('#')) { continue }
  $parts = $t -split '\|', 2
  if ($parts.Count -ne 2) { Write-Output ('SKIP bad line: ' + $t); continue }
  $src = $parts[0].Trim(); $dst = $parts[1].Trim()

  if (-not (Test-Path -LiteralPath $src)) { Write-Output ('SRC MISSING: ' + $src); $fail++; continue }
  $i = Get-Item -LiteralPath $src -Force
  if (($i.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -eq 0) {
    Write-Output ('NOT A LINK: ' + $src); $fail++
  } else {
    Write-Output ('LINK OK: ' + $src + ' -> ' + ($i.Target -join ','))
  }

  $a = @(Get-ChildItem -LiteralPath $src -Recurse -File -Force -ErrorAction SilentlyContinue).Count
  $b = @(Get-ChildItem -LiteralPath $dst -Recurse -File -Force -ErrorAction SilentlyContinue).Count
  if ($a -eq $b) { Write-Output ('  FILE COUNT MATCH: ' + $a) }
  else { Write-Output ('  FILE COUNT DIFF: via-link=' + $a + ' target=' + $b); $fail++ }

  # read-only link usability check: read head bytes of one file through the link
  $one = @(Get-ChildItem -LiteralPath $src -Recurse -File -Force -ErrorAction SilentlyContinue | Select-Object -First 1)
  if ($one.Count -eq 1) {
    try {
      $fs = [System.IO.File]::OpenRead($one[0].FullName)
      $buf = New-Object byte[] 16
      [void]$fs.Read($buf, 0, 16)
      $fs.Close()
      Write-Output '  READ THROUGH LINK OK'
    } catch { Write-Output ('  READ THROUGH LINK FAIL: ' + $_.Exception.Message); $fail++ }
  }
}

Write-Output ''
if ($fail -eq 0) { Write-Output 'VERIFY RESULT: DONE' } else { Write-Output ('VERIFY RESULT: ' + $fail + ' problem(s)') }
exit $fail

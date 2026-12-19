<#
.SYNOPSIS
  Windows PowerShell version of tamper-demo.sh. Downloads a published release,
  shows that hello.exe matches SHA256SUMS, then changes one byte and shows the
  checksum no longer matches. Also checks the GPG signature if gpg is on PATH.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File tests\tamper-demo.ps1
  powershell -ExecutionPolicy Bypass -File tests\tamper-demo.ps1 -Tag v1.0.1
  powershell -ExecutionPolicy Bypass -File tests\tamper-demo.ps1 -ReleaseDir C:\Downloads\v1.0.1
#>
param(
  [string]$Tag = "latest",
  [string]$ReleaseDir = ""
)
$ErrorActionPreference = "Stop"
$Repo = "M-Kwatcher/352-final-project"
$ExpectedFpr = "B948D1790609CE4412CC4D98CF1381A95D262529"
$Root = Split-Path -Parent $PSScriptRoot
$Work = Join-Path ([IO.Path]::GetTempPath()) ("tamper-demo-" + [guid]::NewGuid())
$Orig = Join-Path $Work "original"
New-Item -ItemType Directory -Path $Orig | Out-Null

function Section($t) { Write-Host ""; Write-Host "==== $t ====" -ForegroundColor Cyan }
function ExpectedHash($dir) {
  foreach ($line in Get-Content (Join-Path $dir "SHA256SUMS")) {
    $parts = $line -split '\s+', 2
    if ($parts[1].TrimStart('*') -eq "hello.exe") { return $parts[0].ToLower() }
  }
  throw "hello.exe is not listed in SHA256SUMS"
}
function ActualHash($file) { (Get-FileHash $file -Algorithm SHA256).Hash.ToLower() }
function Gpg {
  # Windows PowerShell 5.1 turns native stderr into errors when
  # $ErrorActionPreference is Stop, so relax it just for gpg calls.
  $ErrorActionPreference = "Continue"
  & gpg @args 2>$null
}
function GpgVerify($dir) {
  # Returns $true only for a good signature made by the release key.
  $out = Gpg --batch --status-fd 1 --verify (Join-Path $dir "SHA256SUMS.asc") (Join-Path $dir "SHA256SUMS")
  return [bool]($out | Select-String "VALIDSIG .* $ExpectedFpr$")
}

try {
  $files = "hello.exe", "SHA256SUMS", "SHA256SUMS.asc"
  if ($ReleaseDir) {
    foreach ($f in $files) { Copy-Item (Join-Path $ReleaseDir $f) $Orig }
    Write-Host "Using release assets from $ReleaseDir"
  } else {
    $base = if ($Tag -eq "latest") { "https://github.com/$Repo/releases/latest/download" }
            else { "https://github.com/$Repo/releases/download/$Tag" }
    Write-Host "Downloading release assets from $base"
    foreach ($f in $files) { Invoke-WebRequest -UseBasicParsing "$base/$f" -OutFile (Join-Path $Orig $f) }
  }

  $haveGpg = [bool](Get-Command gpg -ErrorAction SilentlyContinue)
  if ($haveGpg) {
    $env:GNUPGHOME = Join-Path $Work "gnupg"
    New-Item -ItemType Directory -Path $env:GNUPGHOME | Out-Null
    Gpg --batch --quiet --import (Join-Path $Root "keys\release-signing-key.asc") | Out-Null
  } else {
    Write-Host "gpg not found on PATH: skipping signature checks (install Gpg4win or run from Git Bash)." -ForegroundColor Yellow
  }

  Section "1. The untouched download"
  $exp = ExpectedHash $Orig; $act = ActualHash (Join-Path $Orig "hello.exe")
  Write-Host "SHA256SUMS says : $exp"
  Write-Host "hello.exe hashes: $act"
  if ($exp -ne $act) { throw "The original download does not match SHA256SUMS." }
  Write-Host "-> MATCH: hello.exe is exactly the released file." -ForegroundColor Green
  if ($haveGpg) {
    if (-not (GpgVerify $Orig)) { throw "SHA256SUMS.asc is not a valid signature by the release key." }
    Write-Host "-> Good signature on SHA256SUMS from $ExpectedFpr" -ForegroundColor Green
  }

  Section "2. Change ONE byte of hello.exe"
  $T = Join-Path $Work "tampered"; Copy-Item $Orig $T -Recurse
  $exe = Join-Path $T "hello.exe"
  $bytes = [IO.File]::ReadAllBytes($exe)
  $off = [int]($bytes.Length / 2); $old = $bytes[$off]
  $bytes[$off] = [byte](($old + 1) % 256)
  [IO.File]::WriteAllBytes($exe, $bytes)
  Write-Host "Byte at offset $off changed from $old to $($bytes[$off]) (size still $($bytes.Length) bytes)."
  $exp = ExpectedHash $T; $act = ActualHash $exe
  Write-Host "SHA256SUMS says : $exp"
  Write-Host "hello.exe hashes: $act"
  if ($exp -eq $act) { throw "UNEXPECTED: hashes still match" }
  Write-Host "-> MISMATCH: the modification is detected." -ForegroundColor Red

  Section "3. Attacker rewrites SHA256SUMS to match the modified exe"
  "$act  hello.exe" | Set-Content -Encoding ascii (Join-Path $T "SHA256SUMS")
  Write-Host "SHA256SUMS now says: $(ExpectedHash $T)"
  if ($haveGpg) {
    if (GpgVerify $T) { throw "UNEXPECTED: forged SHA256SUMS verified" }
    Write-Host "-> BAD signature: SHA256SUMS.asc was made for the original SHA256SUMS." -ForegroundColor Red
  } else {
    Write-Host "(Install gpg to see the signature check reject this.)"
  }

  Section "Result"
  Write-Host "DEMO PASSED: the real release verifies and tampering is detected." -ForegroundColor Green
}
finally {
  if ($env:GNUPGHOME -and (Get-Command gpgconf -ErrorAction SilentlyContinue)) {
    $ErrorActionPreference = "Continue"; & gpgconf --kill gpg-agent 2>$null
  }
  Remove-Item Env:GNUPGHOME -ErrorAction SilentlyContinue
  Remove-Item -Recurse -Force $Work -ErrorAction SilentlyContinue
}

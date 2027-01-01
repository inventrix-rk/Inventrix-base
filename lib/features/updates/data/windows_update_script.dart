/// The PowerShell program of `WindowsUpdateInstaller`. ASCII only, and
/// compatible with Windows PowerShell 5.1.
const String windowsUpdateScript = r"""
param(
  [int]$AppPid, [string]$Package, [string]$Sha256, [string]$InstallDir,
  [string]$Exe, [string]$Result, [string]$Self, [string]$SelfHash,
  [switch]$Apply
)
$ErrorActionPreference = 'Stop'

function Save-Result([string]$code, [string]$message) {
  Set-Content -LiteralPath $Result -Value "$code|$message" -Encoding ASCII
}

function New-Folder([string]$path) {
  [void][IO.Directory]::CreateDirectory($path)
}

function Install-Package {
  Add-Type -AssemblyName System.IO.Compression
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $staging = Join-Path $InstallDir '.update-new'
  $previous = Join-Path $InstallDir '.update-previous'
  foreach ($old in @($staging, $previous)) {
    if (Test-Path -LiteralPath $old) { Remove-Item -LiteralPath $old -Recurse -Force }
  }
  New-Folder $staging
  $root = [IO.Path]::GetFullPath($staging) + [IO.Path]::DirectorySeparatorChar
  $names = New-Object System.Collections.Generic.List[string]
  try {
    # The file stays locked from the check until it has been unpacked.
    $stream = [IO.File]::Open($Package, 'Open', 'Read', 'Read')
    try {
      $sha = [Security.Cryptography.SHA256]::Create()
      $actual = [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-', '')
      if ($actual -ne $Sha256) { throw 'The package changed after it was checked.' }
      $stream.Position = 0
      $zip = New-Object IO.Compression.ZipArchive($stream, [IO.Compression.ZipArchiveMode]::Read)
      foreach ($entry in $zip.Entries) {
        $name = $entry.FullName.Replace('\', [IO.Path]::DirectorySeparatorChar).Replace('/', [IO.Path]::DirectorySeparatorChar)
        $target = [IO.Path]::GetFullPath((Join-Path $staging $name))
        if (-not $target.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) {
          throw 'The package contains an unsafe path.'
        }
        if ($name.EndsWith([string][IO.Path]::DirectorySeparatorChar)) {
          New-Folder $target
        } else {
          New-Folder (Split-Path -Parent $target)
          [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $target)
          $names.Add($target.Substring($root.Length))
        }
      }
    } finally { $stream.Dispose() }

    $new = Join-Path $staging $Exe
    if (-not (Test-Path -LiteralPath $new)) { throw 'The package does not contain the application.' }

    # Once the installed app is signed, an update must have the same publisher.
    if (Get-Command Get-AuthenticodeSignature -ErrorAction SilentlyContinue) {
      $current = $null
      try { $current = Get-AuthenticodeSignature -LiteralPath (Join-Path $InstallDir $Exe) } catch { }
      if ($current -and $current.Status -eq 'Valid') {
        $signature = Get-AuthenticodeSignature -LiteralPath $new
        if ($signature.Status -ne 'Valid' -or
            $signature.SignerCertificate.Subject -ne $current.SignerCertificate.Subject) {
          throw 'The update is not signed by the same publisher.'
        }
      }
    }

    $changed = New-Object System.Collections.Generic.List[string]
    try {
      foreach ($name in $names) {
        $to = Join-Path $InstallDir $name
        if (Test-Path -LiteralPath $to -PathType Leaf) {
          $keep = Join-Path $previous $name
          New-Folder (Split-Path -Parent $keep)
          Move-Item -LiteralPath $to -Destination $keep
        }
        $changed.Add($name)
        New-Folder (Split-Path -Parent $to)
        Move-Item -LiteralPath (Join-Path $staging $name) -Destination $to
      }
    } catch {
      foreach ($name in $changed) {
        $to = Join-Path $InstallDir $name
        $keep = Join-Path $previous $name
        if (Test-Path -LiteralPath $to -PathType Leaf) { Remove-Item -LiteralPath $to -Force }
        if (Test-Path -LiteralPath $keep) { Move-Item -LiteralPath $keep -Destination $to }
      }
      throw
    }
  } finally {
    if (Test-Path -LiteralPath $staging) { Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue }
  }
  Remove-Item -LiteralPath $previous -Recurse -Force -ErrorAction SilentlyContinue
}

function Quote([string]$value) { "'" + $value.Replace("'", "''") + "'" }

if ($Apply) {
  # The elevated copy: install and report, never start the app as administrator.
  try { Install-Package; exit 0 }
  catch { Save-Result 'failed' $_.Exception.Message; exit 1 }
}

$running = Get-Process -Id $AppPid -ErrorAction SilentlyContinue
if ($running -and -not $running.WaitForExit(60000)) {
  Save-Result 'failed' 'Inventrix did not close, so nothing was changed.'
  exit 1
}

try {
  $writable = $true
  $probe = Join-Path $InstallDir '.update-probe'
  try { [IO.File]::WriteAllText($probe, ''); Remove-Item -LiteralPath $probe -Force }
  catch { $writable = $false }

  if ($writable) {
    Install-Package
    Save-Result 'ok' ''
  } else {
    $command = '$t=[IO.File]::ReadAllText(' + (Quote $Self) + ');' +
      '$h=[BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($t))).Replace(''-'','''');' +
      'if($h -ne ' + (Quote $SelfHash) + '){exit 3};& ([scriptblock]::Create($t)) -Apply' +
      ' -Package ' + (Quote $Package) + ' -Sha256 ' + (Quote $Sha256) +
      ' -InstallDir ' + (Quote $InstallDir) + ' -Exe ' + (Quote $Exe) +
      ' -Result ' + (Quote $Result)
    $elevated = Start-Process -FilePath (Get-Process -Id $PID).Path -Verb RunAs -Wait -PassThru `
      -WindowStyle Hidden -ArgumentList ('-NoProfile -NonInteractive -Command "' + $command + '"')
    if ($elevated.ExitCode -eq 0) { Save-Result 'ok' '' }
    elseif (-not (Test-Path -LiteralPath $Result)) { Save-Result 'failed' 'The update could not be applied.' }
  }
} catch {
  Save-Result 'failed' $_.Exception.Message
}
# The new version, or the untouched old one.
Start-Process -FilePath (Join-Path $InstallDir $Exe) -WorkingDirectory $InstallDir
""";

<#
Build-Exe.ps1 - rebuilds the single-file TPOS-Builder.exe from this package folder.

What it does:
  1. Zips this package (without build output, logs, TPOS-Output, old exe/payload) into payload.zip.
  2. Compiles Tools\Launcher.cs with the .NET Framework C# compiler (csc.exe) and embeds payload.zip.
  3. Checks that the embedded payload contains the AutoLISP generator, then prints size and SHA256.

Run from the package folder (no input needed):
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Tools\Build-Exe.ps1
Optional: -OutputExe <path>   -CompilerPath <csc.exe>   -ReferenceDirectory <folder of reference dlls>
#>
param(
    [string]$OutputExe,
    [string]$CompilerPath,
    [string]$ReferenceDirectory
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$toolsDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$pkgRoot  = Split-Path -Parent $toolsDir
$pkgName  = Split-Path -Leaf $pkgRoot
if (-not $OutputExe) { $OutputExe = Join-Path (Split-Path -Parent $pkgRoot) 'TPOS-Builder.exe' }
$work = Join-Path ([IO.Path]::GetTempPath()) ('tpos-exe-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force -Path $work | Out-Null
$payload = Join-Path $work 'payload.zip'

# 1. payload.zip
$skipDirs  = @('build', 'TPOS-Output', '.git')
$skipFiles = @('*.log', '*.exe', 'payload.zip')
$sep = [IO.Path]::DirectorySeparatorChar
$zip = [IO.Compression.ZipFile]::Open($payload, 'Create')
try {
    $count = 0
    foreach ($f in (Get-ChildItem -LiteralPath $pkgRoot -Recurse -File -Force)) {
        $rel = $f.FullName.Substring($pkgRoot.Length).TrimStart('\', '/')
        $top = ($rel -split '[\\/]')[0]
        if ($skipDirs -contains $top) { continue }
        $skip = $false
        foreach ($pat in $skipFiles) { if ($f.Name -like $pat) { $skip = $true } }
        if ($skip) { continue }
        $entry = $pkgName + '/' + ($rel -replace '\\', '/')
        [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $f.FullName, $entry, [IO.Compression.CompressionLevel]::Optimal)
        $count++
    }
} finally { $zip.Dispose() }
Write-Host ("payload.zip: {0} files, {1:N0} bytes" -f $count, (Get-Item $payload).Length)

# 2. compile
if (-not $CompilerPath) {
    $cands = @()
    if ($env:windir) {
        $cands += (Join-Path $env:windir 'Microsoft.NET\Framework64\v4.0.30319\csc.exe')
        $cands += (Join-Path $env:windir 'Microsoft.NET\Framework\v4.0.30319\csc.exe')
    }
    $CompilerPath = $cands | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
}
if (-not $CompilerPath -or -not (Test-Path -LiteralPath $CompilerPath)) {
    throw 'csc.exe was not found. It is part of the .NET Framework 4.x that ships with Windows (C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe). Pass -CompilerPath if it is elsewhere.'
}
$asms = 'mscorlib','System','System.Core','System.Windows.Forms','System.Drawing','System.IO.Compression','System.IO.Compression.FileSystem'
$cscArgs = New-Object System.Collections.ArrayList
[void]$cscArgs.AddRange(@('/nologo', '/target:winexe', '/platform:anycpu', '/optimize+', ('/out:' + $OutputExe), ('/resource:' + $payload + ',payload.zip')))
if ($ReferenceDirectory) {
    [void]$cscArgs.AddRange(@('/noconfig', '/nostdlib+'))
    foreach ($a in $asms) { [void]$cscArgs.Add('/reference:' + (Join-Path $ReferenceDirectory ($a + '.dll'))) }
} else {
    foreach ($a in $asms) { if ($a -ne 'mscorlib') { [void]$cscArgs.Add('/reference:' + $a + '.dll') } }
}
[void]$cscArgs.Add((Join-Path $toolsDir 'Launcher.cs'))
$outDir = Split-Path -Parent $OutputExe
if ($outDir -and -not (Test-Path -LiteralPath $outDir)) { New-Item -ItemType Directory -Force -Path $outDir | Out-Null }
& $CompilerPath @cscArgs
if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $OutputExe)) { throw "csc.exe failed (exit $LASTEXITCODE). See the messages above." }

# 3. verify the embedded payload
$z = [IO.Compression.ZipFile]::OpenRead($payload)
try {
    $libEntry = $z.Entries | Where-Object { $_.FullName -like '*/Tools/TposBuild.Lib.ps1' } | Select-Object -First 1
    if (-not $libEntry) { throw 'payload.zip has no Tools/TposBuild.Lib.ps1.' }
    $sr = New-Object IO.StreamReader($libEntry.Open())
    try { $txt = $sr.ReadToEnd() } finally { $sr.Dispose() }
    if ($txt -notmatch 'function New-TposAutoloadLsp') { throw 'payload.zip does not contain the AutoLISP generator (New-TposAutoloadLsp).' }
} finally { $z.Dispose() }
Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue

$exe = Get-Item -LiteralPath $OutputExe
$hash = (Get-FileHash -LiteralPath $OutputExe -Algorithm SHA256).Hash
Write-Host ''
Write-Host 'TPOS-Builder.exe rebuilt (payload verified: contains the AutoLISP generator).'
Write-Host ('  Path  : ' + $exe.FullName)
Write-Host ('  Size  : {0:N0} bytes' -f $exe.Length)
Write-Host ('  SHA256: ' + $hash)
Write-Host 'The .exe is unsigned; Windows SmartScreen may warn on first run (More info > Run anyway).'

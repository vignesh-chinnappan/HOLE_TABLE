<#
Test-RepoClean.ps1 - run before publishing the repository.
Fails (exit 1) if the tree contains compiled/vendor binaries, a personal Windows user path, or terms that point to
cracked / licence-circumvention material. Run from the repository root:
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Tools\Test-RepoClean.ps1
#>
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$self = $MyInvocation.MyCommand.Path
$problems = New-Object System.Collections.ArrayList

$binaryExt = @('.dll', '.exe', '.pdb', '.zip', '.arx', '.crx', '.zrx', '.cuix', '.cui', '.msi', '.rar', '.7z', '.nupkg', '.lic', '.key')
$bad = @('crack', 'keygen', 'key gen', 'xforce', 'x-force', 'amtlib', 'adsklicensing', 'licence bypass', 'license bypass',
         'patched dll', 'activator', 'warez', 'serial number', 'serialnumber')
$userPath = 'C:\\Users\\(?!<|\.\.\.|%|USER|name|YourName)[^\\<\s]+\\'

foreach ($f in (Get-ChildItem -LiteralPath $root -Recurse -File -Force | Where-Object { $_.FullName -notmatch '[\\/]\.git[\\/]' })) {
    $rel = $f.FullName.Substring($root.Length).TrimStart('\', '/')
    if ($binaryExt -contains $f.Extension.ToLowerInvariant()) { [void]$problems.Add("binary/vendor file: $rel"); continue }
    if ($f.FullName -eq $self) { continue }
    $bytes = [IO.File]::ReadAllBytes($f.FullName)
    if ($bytes.Length -ge 2 -and $bytes[0] -eq 0x4D -and $bytes[1] -eq 0x5A) { [void]$problems.Add("executable content: $rel"); continue }
    if ($f.Extension -in @('.ps1', '.cs', '.cmd', '.txt', '.md', '.json')) {
        $text = [Text.Encoding]::UTF8.GetString($bytes)
        if ($f.Extension -in @('.ps1', '.cs', '.cmd') -and ($bytes | Where-Object { $_ -gt 127 } | Select-Object -First 1)) { [void]$problems.Add("non-ASCII characters: $rel") }
        if ($text -match $userPath) { [void]$problems.Add("personal Windows user path in $rel : " + $Matches[0]) }
        foreach ($w in $bad) { if ($text.IndexOf($w, [StringComparison]::OrdinalIgnoreCase) -ge 0) { [void]$problems.Add("suspicious term '$w' in $rel") } }
    }
}
if ($problems.Count -gt 0) {
    Write-Host 'REPOSITORY NOT CLEAN:' -ForegroundColor Red
    $problems | ForEach-Object { Write-Host ('  ' + $_) }
    exit 1
}
Write-Host 'Repository clean: no binaries, no personal user paths, no licence-circumvention terms.' -ForegroundColor Green
exit 0

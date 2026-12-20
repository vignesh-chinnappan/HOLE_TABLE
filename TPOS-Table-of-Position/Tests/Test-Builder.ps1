# Offline self-test of the builder's detection and evidence logic. Needs no CAD and no SDK.
# Run:  powershell -NoProfile -File Tests\Test-Builder.ps1
param([string]$BuildOutput)   # optional: a TPOS output folder from a real build to verify (every DLL needs a loader .lsp)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
. (Join-Path $root 'Tools\TposBuild.Lib.ps1')
$fail = 0
function Check($name, $ok) { if ($ok) { Write-Host "PASS $name" } else { Write-Host "FAIL $name" -ForegroundColor Red; $script:fail++ } }

$tmp = Join-Path ([IO.Path]::GetTempPath()) ('tpos_test_' + [guid]::NewGuid().ToString('N'))
function Touch($p) { $p = $p.Replace('\', [string][IO.Path]::DirectorySeparatorChar); New-Item -ItemType Directory -Force -Path (Split-Path -Parent $p) | Out-Null; [IO.File]::WriteAllText($p, 'x') }
try {
    # complete GstarCAD, incomplete AutoCAD, progeCAD with mixed API versions
    foreach ($f in 'gcad.exe','GcCoreMgd.dll','GcDbMgd.dll','GcMgd.dll') { Touch "$tmp\Gstarsoft\GstarCAD2026\$f" }
    foreach ($f in 'acad.exe','AcMgd.dll') { Touch "$tmp\Autodesk\AutoCAD 2020\$f" }
    foreach ($f in 'pcad.exe','IcCoreMgd_1.dll','IcMgd_1.dll','TD_Mgd_1.dll','IcMgd_2.dll') { Touch "$tmp\PSOFT\progeCAD 2026\$f" }
    foreach ($f in 'ZWCAD.exe','ZwManaged.dll','ZwDatabaseMgd.dll') { Touch "$tmp\ZWSOFT\ZWCAD 2024 MFG\$f" }
    $found = @(Get-TposInstalls -SearchPath $tmp)
    Check 'detects four families' ((($found | Select-Object -ExpandProperty Family | Sort-Object { $_.ToLowerInvariant() } | ForEach-Object { $_.ToLowerInvariant() }) -join ',') -eq 'autocad,gstarcad,progecad,zwcad')
    $g = $found | Where-Object Family -eq 'GstarCAD'
    Check 'Gstar complete' ($g.Buildable -and $g.References.Count -eq 3)
    $a = $found | Where-Object Family -eq 'AutoCAD'
    Check 'AutoCAD incomplete names missing file' ((-not $a.Buildable) -and $a.Missing -contains 'AcDbMgd.dll')
    $p = $found | Where-Object Family -eq 'progeCAD'
    Check 'progeCAD uses one consistent API set' ($p.Buildable -and (($p.References | ForEach-Object { Split-Path -Leaf $_ }) -join ',') -eq 'IcCoreMgd_1.dll,IcMgd_1.dll,TD_Mgd_1.dll')
    $z = $found | Where-Object Family -eq 'ZWCAD'
    Check 'ZWCAD MFG recognised' ($z.Product -eq 'ZWCAD MFG' -and $z.Year -eq 2024)
    Check 'no evidence -> unconfirmed, no guess' ((Get-TposTargetEvidence $g).Status -eq 'Unconfirmed')
    Touch "$tmp\Gstarsoft\GstarCAD2026\gcad.runtimeconfig.json"
    [IO.File]::WriteAllText((Join-Path (Join-Path (Join-Path $tmp 'Gstarsoft') 'GstarCAD2026') 'gcad.runtimeconfig.json'), '{"runtimeOptions":{"tfm":"net8.0","framework":{"name":"Microsoft.WindowsDesktop.App","version":"8.0.0"}}}')
    $ev = Get-TposTargetEvidence $g
    Check 'runtimeconfig -> net8.0-windows' ($ev.Status -eq 'Confirmed' -and $ev.Tfm -eq 'net8.0-windows')
    Check 'tfm input normalisation' ((Resolve-TposTfmInput 'net8.0') -eq 'net8.0-windows' -and -not (Resolve-TposTfmInput 'net99'))
    Check 'moniker mapping' ((ConvertTo-TposTfm '.NETFramework,Version=v4.7.2') -eq 'net472' -and (ConvertTo-TposTfm '.NETCoreApp,Version=v8.0') -eq 'net8.0-windows')
    # AutoLISP loader written next to a built DLL
    $fakeOut = Join-Path $tmp 'out\ZWCAD_2024'
    New-Item -ItemType Directory -Force -Path $fakeOut | Out-Null
    $fakeDll = Join-Path $fakeOut 'TPOS_ZWCAD_2024.dll'
    [IO.File]::WriteAllText($fakeDll, 'x')
    $cadObj = New-Object psobject -Property @{ Product = 'ZWCAD'; Year = 2024; Title = 'ZWCAD 2024' }
    $lsp = New-TposAutoloadLsp -Cad $cadObj -DllPath $fakeDll
    Check 'lsp name follows TPOSZWCAD2024_autoload.lsp style' ((Split-Path -Leaf $lsp) -eq 'TPOSZWCAD2024_autoload.lsp')
    Check 'lsp exists in the DLL folder and is non-empty' ((Test-Path -LiteralPath $lsp -PathType Leaf) -and (Get-Item -LiteralPath $lsp).Length -gt 0 -and (Split-Path -Parent $lsp) -eq $fakeOut)
    $lspBytes = [IO.File]::ReadAllBytes($lsp)
    Check 'lsp has no BOM and is pure ASCII' (-not ($lspBytes.Length -ge 3 -and $lspBytes[0] -eq 0xEF -and $lspBytes[1] -eq 0xBB -and $lspBytes[2] -eq 0xBF) -and -not ($lspBytes | Where-Object { $_ -gt 126 }))
    $lspText = [Text.Encoding]::ASCII.GetString($lspBytes)
    Check 'lsp names the DLL, NETLOADs it and guards a missing file' ($lspText -match 'TPOS_ZWCAD_2024\.dll' -and $lspText -match '_\.NETLOAD' -and $lspText -match '\(findfile' -and $lspText -match 'not loaded')
    Check 'lsp is written as separate lines (not one joined line)' (([IO.File]::ReadAllLines($lsp)).Count -gt 15)
    Check 'lsp has no menu, toolbar or ribbon code (rolled back)' ($lspText -notmatch 'menu' -and $lspText -notmatch 'MENULOAD' -and $lspText -notmatch 'ribbon' -and $lspText -notmatch 'defun c:')
    Check 'lsp has balanced parentheses' ((($lspText -split '"[^"]*"' -join '') -replace '[^()]', '' ).ToCharArray() | Measure-Object | ForEach-Object { $open = ($lspText -split '"[^"]*"' -join '').ToCharArray() | Where-Object { $_ -eq '(' } | Measure-Object | ForEach-Object Count; $close = ($lspText -split '"[^"]*"' -join '').ToCharArray() | Where-Object { $_ -eq ')' } | Measure-Object | ForEach-Object Count; $open -eq $close })
    $accent = Join-Path $tmp ('out\caf' + [char]0x00E9); New-Item -ItemType Directory -Force -Path $accent | Out-Null
    [IO.File]::WriteAllText((Join-Path $accent 'TPOS_X.dll'), 'x')
    $lsp2 = New-TposAutoloadLsp -Cad $cadObj -DllPath (Join-Path $accent 'TPOS_X.dll')
    Check 'non-ASCII path is escaped, file stays ASCII' (-not ([IO.File]::ReadAllBytes($lsp2) | Where-Object { $_ -gt 126 }) -and ([IO.File]::ReadAllText($lsp2) -match '\\U\+00E9'))
    if ($BuildOutput) {
        $dlls = @(Get-ChildItem -LiteralPath $BuildOutput -Recurse -Filter 'TPOS_*.dll' -ErrorAction SilentlyContinue)
        Check "build output $BuildOutput contains at least one DLL" ($dlls.Count -gt 0)
        foreach ($d in $dlls) {
            $l = @(Get-ChildItem -LiteralPath $d.DirectoryName -Filter 'TPOS*_autoload.lsp' -ErrorAction SilentlyContinue)
            Check "loader .lsp exists and is non-empty next to $($d.Name)" ($l.Count -ge 1 -and $l[0].Length -gt 0)
        }
    }
    $pe = Read-TposPe -Path ([object].Assembly.Location) -Deep
    Check 'PE reader parses a managed assembly' ($pe.IsPe -and $pe.IsManaged -and $pe.ClrVersion -like 'v*')
} finally { if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp } }
if ($fail) { Write-Host "$fail check(s) failed" -ForegroundColor Red; exit 1 } else { Write-Host 'All checks passed.' -ForegroundColor Green }

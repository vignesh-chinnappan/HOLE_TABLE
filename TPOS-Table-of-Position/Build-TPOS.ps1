#requires -Version 5.1
<#
.SYNOPSIS
  Builds the TPOS add-in DLL from source against installed CAD products' own managed APIs.
  Runs with NO input by default: it builds every detected CAD whose API files are complete.

.PARAMETER Target     Build only this product: a slug such as ZWCAD_MFG_2026, or part of the title (e.g. "ZWCAD MFG 2026").
.PARAMETER Framework  Target framework override, e.g. net47 / net48 / net8.0-windows (alias: -TargetFramework).
.PARAMETER All        Build every buildable detected CAD without showing the menu.
.PARAMETER NoMenu     Skip the selection menu and build all detected CADs (also automatic when input is redirected).
  The .NET target framework is NEVER asked: it comes from -Framework, the installation, Config\Targets.json, or built-in defaults.
.PARAMETER InstallPath  Build for this exact installation folder only.
.PARAMETER InstallPaths Build for these exact installation folders (several folders separated by '|').
.PARAMETER OutputRoot  Folder where per-CAD output folders and build.log are written.
.PARAMETER SearchPath   Extra folders to search for installations.
.PARAMETER Select       Pick the n-th entry of the detected list.
.PARAMETER ListOnly     Detect and show only.
.PARAMETER RequireTargetingPack  .NET Framework targets: stop instead of using installed runtime assemblies when the targeting pack is missing.
.PARAMETER FrameworkReferenceDirectory / CompilerPath / DotnetPath  Tool overrides.
#>
[CmdletBinding()]
param(
    [string]$Target,
    [Alias('TargetFramework')][string]$Framework,
    [switch]$All,
    [switch]$NoMenu,
    [string]$InstallPath,
    [string[]]$InstallPaths,
    [string]$OutputRoot,
    [string[]]$SearchPath,
    [int]$Select,
    [switch]$ListOnly,
    [switch]$RequireTargetingPack,
    [string]$FrameworkReferenceDirectory,
    [string]$CompilerPath,
    [string]$DotnetPath
)

$ErrorActionPreference = 'Stop'
$packageRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path (Join-Path $packageRoot 'Tools') 'TposBuild.Lib.ps1')

$buildOutputRoot = if ($OutputRoot) { [Environment]::ExpandEnvironmentVariables($OutputRoot) } else { Join-Path $packageRoot 'build' }
New-Item -ItemType Directory -Force -Path $buildOutputRoot | Out-Null
$buildOutputRoot = [IO.Path]::GetFullPath($buildOutputRoot)
$logDir = $buildOutputRoot
$transcribing = $false
try { Start-Transcript -Path (Join-Path $logDir 'build.log') -Force | Out-Null; $transcribing = $true } catch { }

function Read-Selection {
    # Numbered menu: "7", "1,3", or "A" for all. Re-asks on invalid input; no other question is ever asked.
    param($Installs)
    for ($try = 0; $try -lt 5; $try++) {
        $answer = (Read-Host ("Enter number(s) to build, e.g. 7 or 1,3  (A = all, 1-{0})" -f $Installs.Count)).Trim()
        if ($answer -match '^[Aa]') { return @($Installs) }
        $picked = New-Object System.Collections.ArrayList
        $valid = $answer.Length -gt 0
        foreach ($part in ($answer -split '[,\s;]+' | Where-Object { $_ })) {
            $n = 0
            if ([int]::TryParse($part, [ref]$n) -and $n -ge 1 -and $n -le $Installs.Count) { if (-not $picked.Contains($n)) { [void]$picked.Add($n) } }
            else { $valid = $false }
        }
        if ($valid -and $picked.Count -gt 0) { return @($picked | Sort-Object | ForEach-Object { $Installs[$_ - 1] }) }
        Write-Host "  Not a valid choice. Use numbers from the list separated by commas, or A for all." -ForegroundColor Yellow
    }
    throw 'No valid selection was entered. Nothing was built.'
}

function Show-Installs {
    param($Installs, $EvidenceByRoot)
    Write-Host ''
    Write-Host 'Detected CAD installations' -ForegroundColor Cyan
    for ($i = 0; $i -lt $Installs.Count; $i++) {
        $c = $Installs[$i]; $ev = $EvidenceByRoot[$c.Root]
        Write-Host ('[{0}] {1}   slug: {2}' -f ($i + 1), $c.Title, $c.Slug) -ForegroundColor White
        Write-Host ('      version : {0}' -f $(if ($c.Version) { $c.Version } else { '(not reported by the executable)' }))
        Write-Host ('      folder  : {0}' -f $c.Root)
        if ($c.Buildable) {
            Write-Host ('      API     : complete - {0}' -f (($c.References | ForEach-Object { Split-Path -Leaf $_ }) -join ', '))
            if ($ev.Status -eq 'Confirmed') { Write-Host ('      .NET    : {0} (confirmed: {1})' -f $ev.Tfm, $ev.Reason) }
            else { Write-Host '      .NET    : not stated by the installation (Config\Targets.json / built-in default will be used)' }
        } else {
            Write-Host ('      API     : INCOMPLETE - missing {0}  (will be skipped)' -f ($c.Missing -join ', ')) -ForegroundColor Yellow
        }
        foreach ($n in $c.Notes) { Write-Host ('      note    : {0}' -f $n) }
    }
    Write-Host ''
}

function Resolve-Target {
    # Order: -Framework, installation evidence, Config\Targets.json, built-in default, (interactive) question.
    # Returns @{ Tfm; Origin } or $null with the reason in $script:SkipReason.
    param($Cad, $Evidence)
    $script:SkipReason = ''
    if ($Framework) {
        $t = Resolve-TposTfmInput $Framework
        if (-not $t) { $script:SkipReason = "unsupported -Framework '$Framework'"; return $null }
        $err = Test-TposTfmAgainstEvidence $t $Evidence
        if ($err) { $script:SkipReason = "-Framework $t rejected: $err"; return $null }
        return @{ Tfm = $t; Origin = 'given with -Framework' }
    }
    if ($Evidence.Status -eq 'Confirmed') { return @{ Tfm = $Evidence.Tfm; Origin = 'read from the installation: ' + $Evidence.Reason } }
    $saved = Get-TposSavedTarget $packageRoot $Cad
    if ($saved) {
        $err = Test-TposTfmAgainstEvidence $saved $Evidence
        if (-not $err) { return @{ Tfm = $saved; Origin = 'Config\Targets.json (pre-configured or saved earlier); NOT stated by the installation' } }
        Write-Warning "Config\Targets.json says $saved for $($Cad.Title) but $err Ignoring that entry."
    }
    $d = Get-TposDefaultTarget $Cad $Evidence
    if ($d -and -not (Test-TposTfmAgainstEvidence $d.Tfm $Evidence)) { return @{ Tfm = $d.Tfm; Origin = $d.Why + '; NOT stated by the installation' } }
    $script:SkipReason = 'no target could be determined (add an entry for it to Config\Targets.json or use -Framework)'
    return $null
}

$exitCode = 0
$status = $null
try {
    Write-Host 'TPOS builder' -ForegroundColor Cyan
    if ($InstallPath -and $InstallPaths) { throw 'Use either -InstallPath or -InstallPaths, not both.' }
    if (($All -or $NoMenu) -and ($InstallPath -or $InstallPaths -or $Target -or $Select -gt 0)) { throw 'Choose one build selector: -All/-NoMenu, -InstallPath(s), -Target, or -Select.' }
    $installs = @(Get-TposInstalls -InstallPath $InstallPath -SearchPath $SearchPath)
    if ($InstallPaths) {
        # powershell -File cannot bind several space-separated values to an array, so the GUI joins them with '|' (never valid in a path).
        $requestedRoots = @($InstallPaths | ForEach-Object { $_ -split '\|' } | Where-Object { $_ } | ForEach-Object { Get-TposNormalPath $_.Trim() } | Where-Object { $_ })
        $matched = @($installs | Where-Object { $requestedRoots -contains (Get-TposNormalPath $_.Root) })
        $missingRoots = @($requestedRoots | Where-Object { $path = $_; -not ($matched | Where-Object { (Get-TposNormalPath $_.Root) -eq $path }) })
        if ($missingRoots.Count -gt 0) { throw ('These selected CAD installation folders were not detected: ' + ($missingRoots -join '; ')) }
        $installs = $matched
    }
    if ($installs.Count -eq 0) {
        throw 'No supported CAD installation was found (AutoCAD, ZWCAD / ZWCAD MFG, progeCAD, GstarCAD). Run again with -InstallPath "<folder containing the CAD executable>" or -SearchPath "<parent folder>".'
    }
    $evidenceByRoot = @{}
    foreach ($c in $installs) {
        if ($c.Buildable) { $evidenceByRoot[$c.Root] = Get-TposTargetEvidence $c }
        else { $evidenceByRoot[$c.Root] = New-Object psobject -Property @{ Status = 'Unconfirmed'; Tfm = $null; Reason = ''; Items = @(); ClrVersions = @() } }
    }
    Show-Installs $installs $evidenceByRoot
    if ($ListOnly) { return }

    # Which installs to build
    $chosen = @($installs)
    if ($Select -gt 0) {
        if ($Select -gt $installs.Count) { throw "-Select $Select is out of range (1-$($installs.Count))." }
        $chosen = @($installs[$Select - 1])
    } elseif ($Target) {
        $key = ($Target -replace '[^A-Za-z0-9]+', '_').Trim('_').ToLowerInvariant()
        $chosen = @($installs | Where-Object { $_.Slug.ToLowerInvariant() -eq $key })
        if ($chosen.Count -eq 0) { $chosen = @($installs | Where-Object { $_.Slug.ToLowerInvariant().Contains($key) }) }
        if ($chosen.Count -eq 0) { throw "-Target '$Target' matches no detected product. Detected slugs: $(($installs | ForEach-Object { $_.Slug }) -join ', ')" }
    } elseif (-not $All -and -not $NoMenu -and -not $InstallPath -and -not $InstallPaths -and -not [Console]::IsInputRedirected -and [Environment]::UserInteractive) {
        Write-Host '[A] All of the above' -ForegroundColor White
        $chosen = @(Read-Selection $installs)
    }

    $dotnetInfo = Get-TposDotnetInfo $DotnetPath
    Write-Host ('Build tools: dotnet SDKs [{0}]; .NET Framework runtime {1}. (A runtime alone cannot compile; SDK / targeting pack are checked per target.)' -f
        $(if ($dotnetInfo.Sdks.Count) { ($dotnetInfo.Sdks | ForEach-Object { $_.Version }) -join ', ' } else { 'none' }),
        $(if (($r = Get-TposNetFxRelease)) { $r.Version } else { 'n/a' })) -ForegroundColor Cyan

    $summary = New-Object System.Collections.ArrayList
    foreach ($cad in $chosen) {
        Write-Host ''
        Write-Host ("=== {0} ===" -f $cad.Title) -ForegroundColor Green
        if (-not $cad.Buildable) {
            [void]$summary.Add(@{ Title = $cad.Title; Result = 'SKIPPED'; Detail = 'missing API files: ' + ($cad.Missing -join ', ') })
            Write-Host ('Skipped: missing ' + ($cad.Missing -join ', ')) -ForegroundColor Yellow
            continue
        }
        $plan = Resolve-Target $cad $evidenceByRoot[$cad.Root]
        if (-not $plan) {
            [void]$summary.Add(@{ Title = $cad.Title; Result = 'SKIPPED'; Detail = $script:SkipReason })
            Write-Host ("Skipped: " + $script:SkipReason) -ForegroundColor Yellow
            continue
        }
        Write-Host ("Target framework: {0}  ({1})" -f $plan.Tfm, $plan.Origin)
        try {
            $result = Invoke-TposBuild -Cad $cad -Tfm $plan.Tfm -TfmOrigin $plan.Origin -PackageRoot $packageRoot `
                -OutputRoot $buildOutputRoot `
                -DotnetOverride $DotnetPath -CompilerOverride $CompilerPath -FrameworkReferenceDirectory $FrameworkReferenceDirectory `
                -AllowRuntimeFallback:(-not $RequireTargetingPack)
            [void]$summary.Add(@{ Title = $cad.Title; Result = 'BUILT'; Detail = $result.Dll; Lsp = $result.Lsp; Warnings = @($result.Warnings) })
        } catch {
            [void]$summary.Add(@{ Title = $cad.Title; Result = 'FAILED'; Detail = $_.Exception.Message })
            Write-Host ('FAILED: ' + $_.Exception.Message) -ForegroundColor Red
        }
    }

    Write-Host ''
    Write-Host 'Summary' -ForegroundColor Cyan
    foreach ($row in $summary) {
        $color = switch ($row.Result) { 'BUILT' { 'Green' } 'FAILED' { 'Red' } default { 'Yellow' } }
        Write-Host ('  {0,-8} {1}' -f $row.Result, $row.Title) -ForegroundColor $color
        Write-Host ('           ' + $row.Detail)
        if ($row.Lsp) { Write-Host ('           LSP: ' + $row.Lsp) }
        foreach ($w in @($row.Warnings)) { if ($w) { Write-Host ('           warning: ' + $w) -ForegroundColor Yellow } }
    }
    $built = @($summary | Where-Object { $_.Result -eq 'BUILT' })
    $failed = @($summary | Where-Object { $_.Result -eq 'FAILED' })
    $skipped = @($summary | Where-Object { $_.Result -eq 'SKIPPED' })
    $warnCount = 0; foreach ($b in $built) { $warnCount += @($b.Warnings | Where-Object { $_ }).Count }
    if ($failed.Count -gt 0 -or $built.Count -eq 0) { $status = 'BUILD FAILED'; $exitCode = 1; $bannerColor = 'Red' }
    elseif ($warnCount -gt 0 -or $skipped.Count -gt 0) { $status = 'BUILD SUCCEEDED WITH WARNINGS'; $bannerColor = 'Yellow' }
    else { $status = 'BUILD SUCCEEDED'; $bannerColor = 'Green' }
} catch {
    Write-Host ('ERROR: ' + $_.Exception.Message) -ForegroundColor Red
    $exitCode = 1
} finally {
    if (-not $status) { $status = 'BUILD FAILED'; $bannerColor = 'Red'; $built = @(); $warnCount = 0; $failed = @(); $skipped = @() }
    $bar = '=' * 70
    Write-Host ''
    Write-Host $bar -ForegroundColor $bannerColor
    Write-Host ("  {0}    (exit code {1})" -f $status, $exitCode) -ForegroundColor $bannerColor
    Write-Host ("  built: {0}   failed: {1}   skipped: {2}   compiler/tool warnings: {3}" -f @($built).Count, @($failed).Count, @($skipped).Count, $warnCount) -ForegroundColor $bannerColor
    foreach ($b in @($built)) { Write-Host ('  DLL: ' + $b.Detail) -ForegroundColor $bannerColor; if ($b.Lsp) { Write-Host ('  LSP: ' + $b.Lsp) -ForegroundColor $bannerColor } }
    foreach ($f in @($failed)) { Write-Host ('  FAILED : ' + $f.Title) -ForegroundColor $bannerColor }
    foreach ($k in @($skipped)) { Write-Host ('  SKIPPED: ' + $k.Title + ' - ' + $k.Detail) -ForegroundColor $bannerColor }
    Write-Host ('  Full compiler output / warnings / errors: ' + (Join-Path $logDir 'build.log')) -ForegroundColor $bannerColor
    if (@($built).Count -gt 0) { Write-Host '  Not yet loaded in a CAD: use NETLOAD on the DLL, then run TPOSUI.' -ForegroundColor $bannerColor }
    Write-Host $bar -ForegroundColor $bannerColor
    if ($transcribing) { try { Stop-Transcript | Out-Null } catch { } }
}
exit $exitCode

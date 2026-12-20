# TposBuild.Lib.ps1 - helper functions for Build-TPOS.ps1.
# ASCII only and Windows PowerShell 5.1 compatible (also runs in PowerShell 7).
# Nothing in here guesses: every value is either read from the selected installation,
# supplied by the user, or reported as unconfirmed.

$script:HostNamespaceRoots = @('Autodesk.AutoCAD', 'ZwSoft.ZwCAD', 'Teigha', 'IntelliCAD', 'Gssoft.Gscad')

function Test-TposWindows {
    return ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT)
}

function Get-TposFamilies {
    # One entry per supported CAD family. Source is the adapter that matches that family's
    # managed API; HostNamespaces are the namespaces the adapter must compile against.
    return @(
        @{ Family = 'AutoCAD';  Exe = @('acad.exe');  NamePattern = 'AutoCAD';
           Source = 'Source\AutoCAD\TPOSAutoCAD.cs';     HostNamespaces = @('Autodesk.AutoCAD');
           Required = @('AcMgd.dll', 'AcDbMgd.dll');      Optional = @('AcCoreMgd.dll'); Patterns = @() },
        @{ Family = 'ZWCAD';    Exe = @('ZWCAD.exe'); NamePattern = 'ZWCAD';
           Source = 'Source\ZWCAD\TPOSZWCAD.cs';         HostNamespaces = @('ZwSoft.ZwCAD');
           Required = @('ZwManaged.dll', 'ZwDatabaseMgd.dll'); Optional = @(); Patterns = @() },
        @{ Family = 'progeCAD'; Exe = @('pcad.exe');  NamePattern = 'progeCAD';
           Source = 'Source\progeCAD\TPOSprogeCAD.cs';   HostNamespaces = @('IntelliCAD', 'Teigha');
           Required = @(); Optional = @(); Patterns = @('IcCoreMgd_', 'IcMgd_', 'TD_Mgd_') },
        @{ Family = 'GstarCAD'; Exe = @('gcad.exe');  NamePattern = 'GstarCAD';
           Source = 'Source\GstarCAD\TPOSGstarCAD.cs';   HostNamespaces = @('Gssoft.Gscad');
           Required = @('GcCoreMgd.dll', 'GcDbMgd.dll', 'GcMgd.dll'); Optional = @(); Patterns = @() }
    )
}

# ---------------------------------------------------------------------------------------
# PE / managed-assembly inspection (no CAD, no .NET SDK needed)
# ---------------------------------------------------------------------------------------

function Read-TposPe {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [switch]$Deep   # also read the CLR header and the assembly's TargetFramework attribute
    )
    $r = New-Object psobject -Property @{
        Path = $Path; IsPe = $false; Machine = ''; IsManaged = $false; IsIlOnly = $false
        ClrVersion = ''; TargetFrameworks = @(); Error = ''
    }
    $bytes = $null
    try {
        if ($Deep) { $bytes = [IO.File]::ReadAllBytes($Path) }
        else {
            $fs = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
            try {
                $len = [int][Math]::Min(65536, $fs.Length)
                $bytes = New-Object byte[] $len
                [void]$fs.Read($bytes, 0, $len)
            } finally { $fs.Dispose() }
        }
    } catch { $r.Error = $_.Exception.Message; return $r }

    if ($bytes.Length -lt 0x100 -or $bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A) { $r.Error = 'not a PE file'; return $r }
    $pe = [BitConverter]::ToInt32($bytes, 0x3C)
    if ($pe -lt 0 -or ($pe + 24) -gt $bytes.Length -or [BitConverter]::ToUInt32($bytes, $pe) -ne 0x00004550) {
        $r.Error = 'invalid PE header'; return $r
    }
    $r.IsPe = $true
    $machine = [BitConverter]::ToUInt16($bytes, $pe + 4)
    switch ($machine) {
        0x014C { $r.Machine = 'x86' }
        0x8664 { $r.Machine = 'x64' }
        0xAA64 { $r.Machine = 'arm64' }
        default { $r.Machine = ('0x{0:X}' -f $machine) }
    }
    if (-not $Deep) { return $r }

    $sections = [BitConverter]::ToUInt16($bytes, $pe + 6)
    $optSize = [BitConverter]::ToUInt16($bytes, $pe + 20)
    $opt = $pe + 24
    $magic = [BitConverter]::ToUInt16($bytes, $opt)
    if ($magic -eq 0x10B) { $dirs = $opt + 96 } elseif ($magic -eq 0x20B) { $dirs = $opt + 112 } else { return $r }
    $cliRva = [BitConverter]::ToUInt32($bytes, $dirs + 14 * 8)
    if ($cliRva -eq 0) { return $r }

    $sectionTable = $opt + $optSize
    $rvaToOffset = {
        param([uint32]$rva)
        for ($i = 0; $i -lt $sections; $i++) {
            $s = $sectionTable + 40 * $i
            $va = [BitConverter]::ToUInt32($bytes, $s + 12)
            $raw = [BitConverter]::ToUInt32($bytes, $s + 16)
            $ptr = [BitConverter]::ToUInt32($bytes, $s + 20)
            if ($rva -ge $va -and $rva -lt ($va + [Math]::Max($raw, [BitConverter]::ToUInt32($bytes, $s + 8)))) {
                return [int]($rva - $va + $ptr)
            }
        }
        return -1
    }
    $cli = & $rvaToOffset $cliRva
    if ($cli -lt 0 -or ($cli + 20) -gt $bytes.Length) { return $r }
    $r.IsManaged = $true
    $r.IsIlOnly = (([BitConverter]::ToUInt32($bytes, $cli + 16) -band 1) -eq 1)
    $mdRva = [BitConverter]::ToUInt32($bytes, $cli + 8)
    $md = & $rvaToOffset $mdRva
    if ($md -ge 0 -and ($md + 20) -lt $bytes.Length -and [BitConverter]::ToUInt32($bytes, $md) -eq 0x424A5342) {
        $vlen = [BitConverter]::ToInt32($bytes, $md + 12)
        if ($vlen -gt 0 -and $vlen -lt 256 -and ($md + 16 + $vlen) -le $bytes.Length) {
            $r.ClrVersion = ([Text.Encoding]::ASCII.GetString($bytes, $md + 16, $vlen)).Trim([char]0)
        }
    }

    # TargetFrameworkAttribute: its string is stored in the metadata blob as
    # 01 00 <length> ".NETFramework,Version=v4.8" ...; require that exact prolog.
    $text = [Text.Encoding]::GetEncoding(28591).GetString($bytes)
    $found = New-Object System.Collections.ArrayList
    foreach ($m in [regex]::Matches($text, '\.NET(?:Framework|CoreApp|Standard),Version=v\d+(?:\.\d+){1,3}')) {
        $i = $m.Index
        if ($i -ge 3 -and $bytes[$i - 3] -eq 1 -and $bytes[$i - 2] -eq 0 -and $bytes[$i - 1] -eq $m.Length) {
            if (-not $found.Contains($m.Value)) { [void]$found.Add($m.Value) }
        }
    }
    $r.TargetFrameworks = @($found)
    return $r
}

function ConvertTo-TposTfm {
    # '.NETFramework,Version=v4.8' -> net48 ; '.NETCoreApp,Version=v8.0' -> net8.0-windows ; else $null
    param([string]$Moniker)
    $m = [regex]::Match($Moniker, '^\.NETFramework,Version=v(\d+)\.(\d+)(?:\.(\d+))?$')
    if ($m.Success) {
        $tfm = 'net' + $m.Groups[1].Value + $m.Groups[2].Value
        if ($m.Groups[3].Success -and $m.Groups[3].Value -ne '0') { $tfm += $m.Groups[3].Value }
        return $tfm
    }
    $m = [regex]::Match($Moniker, '^\.NETCoreApp,Version=v(\d+)\.(\d+)')
    if ($m.Success -and [int]$m.Groups[1].Value -ge 5) { return ('net{0}.{1}-windows' -f $m.Groups[1].Value, $m.Groups[2].Value) }
    return $null
}

function Get-TposTfmInfo {
    # Classifies a target framework moniker. Returns $null when it is not supported by this builder.
    param([string]$Tfm)
    if ($Tfm -match '^net(20|35|40|403|45|451|452|46|461|462|47|471|472|48|481)$') {
        $digits = $Matches[1]
        $ver = if ($digits.Length -eq 2) { [double]($digits.Substring(0, 1) + '.' + $digits.Substring(1, 1)) } else { 0 }
        $rank = [int]($digits.PadRight(3, '0'))
        return New-Object psobject -Property @{ Tfm = $Tfm; Modern = $false; Major = 0; Rank = $rank; Version = $ver }
    }
    if ($Tfm -match '^net(\d+)\.(\d+)-windows$' -and [int]$Matches[1] -ge 5) {
        return New-Object psobject -Property @{ Tfm = $Tfm; Modern = $true; Major = [int]$Matches[1]; Rank = (100000 + [int]$Matches[1] * 100 + [int]$Matches[2]); Version = 0 }
    }
    return $null
}

function Resolve-TposTfmInput {
    # Accepts what a person types (net48, v4.8, net8.0, net8.0-windows) and normalizes it.
    param([string]$Text)
    $t = ([string]$Text).Trim().ToLowerInvariant()
    if ($t -match '^net(\d+)\.(\d+)$' -and [int]$Matches[1] -ge 5) { $t = $t + '-windows' }
    if (-not (Get-TposTfmInfo $t)) { return $null }
    return $t
}

# ---------------------------------------------------------------------------------------
# Detection of installed CAD products
# ---------------------------------------------------------------------------------------

function Get-TposNormalPath {
    param([string]$Path)
    try { return [IO.Path]::GetFullPath($Path).TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar) }
    catch { return $null }
}

function Add-TposRootHint {
    param($List, [string]$Path, [string]$Name, [string]$Source)
    if (-not $Path) { return }
    $normal = Get-TposNormalPath $Path
    if ($normal -and (Test-Path -LiteralPath $normal -PathType Container)) {
        [void]$List.Add((New-Object psobject -Property @{ Path = $normal; Name = $Name; Source = $Source }))
    }
}

function Get-TposRegistryRootHints {
    param($List)
    if (-not (Test-TposWindows)) { return }
    $namePattern = '(AutoCAD|ZWCAD|progeCAD|GstarCAD)'
    $uninstall = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    foreach ($key in $uninstall) {
        foreach ($entry in @(Get-ItemProperty -Path $key -ErrorAction SilentlyContinue)) {
            $display = [string]$entry.DisplayName
            if ($display -notmatch $namePattern) { continue }
            $location = [string]$entry.InstallLocation
            if (-not $location -and $entry.DisplayIcon) {
                $icon = ([string]$entry.DisplayIcon -split ',')[0].Trim('"')
                if ($icon) { $location = Split-Path -Parent $icon }
            }
            Add-TposRootHint $List $location $display 'registry: uninstall entry'
        }
    }
    # Autodesk records the install folder per product release.
    foreach ($hive in @('HKLM:\SOFTWARE\Autodesk\AutoCAD', 'HKLM:\SOFTWARE\WOW6432Node\Autodesk\AutoCAD')) {
        foreach ($release in @(Get-ChildItem -Path $hive -ErrorAction SilentlyContinue)) {
            foreach ($product in @(Get-ChildItem -Path $release.PSPath -ErrorAction SilentlyContinue)) {
                $p = Get-ItemProperty -Path $product.PSPath -ErrorAction SilentlyContinue
                if ($p -and $p.AcadLocation) { Add-TposRootHint $List ([string]$p.AcadLocation) ([string]$p.ProductName) 'registry: Autodesk product key' }
            }
        }
    }
    # Other vendors: look for install-folder values below their own vendor keys.
    foreach ($vendorKey in @('ZWSOFT', 'PSOFT', 'Gstarsoft')) {
        foreach ($hive in @("HKLM:\SOFTWARE\$vendorKey", "HKLM:\SOFTWARE\WOW6432Node\$vendorKey")) {
            if (-not (Test-Path -Path $hive)) { continue }
            $keys = @(Get-Item -Path $hive) + @(Get-ChildItem -Path $hive -Recurse -Depth 3 -ErrorAction SilentlyContinue)
            foreach ($k in $keys) {
                $props = Get-ItemProperty -Path $k.PSPath -ErrorAction SilentlyContinue
                if (-not $props) { continue }
                foreach ($prop in $props.PSObject.Properties) {
                    if ($prop.Name -match 'Install|Path|Dir|Location|Root' -and $prop.Value -is [string] -and $prop.Value -match '^[A-Za-z]:\\') {
                        Add-TposRootHint $List $prop.Value ($k.PSChildName) ('registry: ' + $vendorKey)
                    }
                }
            }
        }
    }
}

function Get-TposFileSystemRootHints {
    param($List, [string[]]$ExtraPaths)
    $parents = New-Object System.Collections.ArrayList
    $programFolders = New-Object System.Collections.ArrayList
    foreach ($f in @([Environment]::GetFolderPath('ProgramFiles'), [Environment]::GetFolderPath('ProgramFilesX86'), $env:ProgramW6432)) {
        if ($f) { [void]$programFolders.Add($f) }
    }
    if (Test-TposWindows) {
        foreach ($drive in [IO.DriveInfo]::GetDrives()) {
            if ($drive.DriveType -ne [IO.DriveType]::Fixed -or -not $drive.IsReady) { continue }
            foreach ($rel in @('Program Files', 'Program Files (x86)')) { [void]$programFolders.Add((Join-Path $drive.RootDirectory.FullName $rel)) }
        }
    }
    foreach ($pf in $programFolders) {
        if (-not (Test-Path -LiteralPath $pf -PathType Container)) { continue }
        foreach ($vendor in @('Autodesk', 'ZWSOFT', 'PSOFT', 'Gstarsoft')) {
            $v = Join-Path $pf $vendor
            if (Test-Path -LiteralPath $v -PathType Container) { [void]$parents.Add($v) }
        }
        foreach ($dir in @(Get-ChildItem -LiteralPath $pf -Directory -ErrorAction SilentlyContinue)) {
            if ($dir.Name -match '(AutoCAD|ZWCAD|progeCAD|GstarCAD)') { Add-TposRootHint $List $dir.FullName $dir.Name 'folder scan' }
        }
    }
    foreach ($parent in $parents) {
        foreach ($dir in @(Get-ChildItem -LiteralPath $parent -Directory -ErrorAction SilentlyContinue)) {
            if ($dir.Name -match '(AutoCAD|ZWCAD|progeCAD|GstarCAD)') { Add-TposRootHint $List $dir.FullName $dir.Name 'folder scan' }
        }
    }
    # Folders the person pointed at: the folder itself, its children and grandchildren.
    foreach ($extra in @($ExtraPaths)) {
        if (-not $extra -or -not (Test-Path -LiteralPath $extra -PathType Container)) { continue }
        Add-TposRootHint $List $extra '' 'user-supplied path'
        foreach ($child in @(Get-ChildItem -LiteralPath $extra -Directory -ErrorAction SilentlyContinue)) {
            Add-TposRootHint $List $child.FullName $child.Name 'user-supplied path'
            foreach ($grand in @(Get-ChildItem -LiteralPath $child.FullName -Directory -ErrorAction SilentlyContinue)) {
                Add-TposRootHint $List $grand.FullName $grand.Name 'user-supplied path'
            }
        }
    }
}

function Find-TposExe {
    param([string]$Root, $Family)
    foreach ($name in $Family.Exe) {
        $p = Join-Path $Root $name
        if (Test-Path -LiteralPath $p -PathType Leaf) { return $p }
    }
    if ($Family.Family -eq 'ZWCAD') {
        # Variant editions may name the executable differently; skip helper executables.
        foreach ($file in @(Get-ChildItem -LiteralPath $Root -File -Filter 'ZWCAD*.exe' -ErrorAction SilentlyContinue | Sort-Object Name)) {
            if ($file.Name -notmatch 'update|regist|uninst|crash|report|setup|install') { return $file.FullName }
        }
    }
    return $null
}

function Get-TposApiReferences {
    # Resolves the managed API assemblies that belong to this installation. Never looks anywhere else.
    param([string]$Root, $Family)
    $refs = New-Object System.Collections.ArrayList
    $missing = New-Object System.Collections.ArrayList
    $notes = New-Object System.Collections.ArrayList
    foreach ($name in $Family.Required) {
        $p = Join-Path $Root $name
        if (Test-Path -LiteralPath $p -PathType Leaf) { [void]$refs.Add($p) } else { [void]$missing.Add($name) }
    }
    foreach ($name in $Family.Optional) {
        $p = Join-Path $Root $name
        if (Test-Path -LiteralPath $p -PathType Leaf) { [void]$refs.Add($p) }
    }
    if ($Family.Patterns.Count -gt 0) {
        # progeCAD ships versioned sets (IcCoreMgd_<ver>.dll, IcMgd_<ver>.dll, TD_Mgd_<ver>.dll):
        # take all three from the same version suffix so API files of different builds are never mixed.
        $suffixSets = @()
        foreach ($prefix in $Family.Patterns) {
            $suffixes = @(Get-ChildItem -LiteralPath $Root -File -Filter ($prefix + '*.dll') -ErrorAction SilentlyContinue |
                ForEach-Object { $_.Name.Substring($prefix.Length) })
            $suffixSets += , $suffixes
        }
        $common = @($suffixSets[0] | Where-Object { $s = $_; ($suffixSets[1] -contains $s) -and ($suffixSets[2] -contains $s) } | Sort-Object -Descending)
        if ($common.Count -gt 0) {
            foreach ($prefix in $Family.Patterns) { [void]$refs.Add((Join-Path $Root ($prefix + $common[0]))) }
            if ($common.Count -gt 1) { [void]$notes.Add('Several API sets are installed (' + ($common -join ', ') + '); using ' + $common[0] + '.') }
        } else {
            foreach ($prefix in $Family.Patterns) { [void]$missing.Add($prefix + '<version>.dll (same <version> for all three files)') }
        }
    }
    return New-Object psobject -Property @{ Refs = @($refs); Missing = @($missing); Notes = @($notes) }
}

function Get-TposYear {
    param([string[]]$Texts)
    foreach ($t in $Texts) {
        $m = [regex]::Match([string]$t, '(?<![0-9])(19[89][0-9]|20[0-9]{2})(?![0-9])')
        if ($m.Success) { return [int]$m.Groups[1].Value }
    }
    return $null
}

function Get-TposInstalls {
    # Detects installed AutoCAD / ZWCAD (incl. MFG) / progeCAD / GstarCAD products.
    # A product is reported as detected when its executable is found; whether it can be built
    # for is a separate question answered by .Missing (the managed API files).
    param([string]$InstallPath, [string[]]$SearchPath)
    $hints = New-Object System.Collections.ArrayList
    if ($InstallPath) {
        if (-not (Test-Path -LiteralPath $InstallPath -PathType Container)) { throw "InstallPath does not exist: $InstallPath" }
        Add-TposRootHint $hints $InstallPath '' 'InstallPath parameter'
    } else {
        Get-TposRegistryRootHints $hints
        Get-TposFileSystemRootHints $hints $SearchPath
    }
    $families = Get-TposFamilies
    $seen = @{}
    $found = New-Object System.Collections.ArrayList
    foreach ($hint in $hints) {
        $key = $hint.Path.ToLowerInvariant()
        if ($seen.ContainsKey($key)) { continue }
        $seen[$key] = $true
        foreach ($family in $families) {
            $exe = Find-TposExe $hint.Path $family
            if (-not $exe) { continue }
            $vi = (Get-Item -LiteralPath $exe).VersionInfo
            $leaf = Split-Path -Leaf $hint.Path
            $isMfg = (($leaf + ' ' + $hint.Name) -match 'MFG')
            $product = $family.Family
            if ($family.Family -eq 'ZWCAD' -and $isMfg) { $product = 'ZWCAD MFG' }
            $year = Get-TposYear @($hint.Name, $leaf)
            $fileVersion = [string]$vi.FileVersion
            if (-not $fileVersion) { $fileVersion = [string]$vi.ProductVersion }
            $title = if ($year) { "$product $year" } else { "$product (version $fileVersion)" }
            $api = Get-TposApiReferences $hint.Path $family
            $slug = ($title -replace '[^A-Za-z0-9]+', '_').Trim('_')
            [void]$found.Add((New-Object psobject -Property @{
                Family = $family.Family; FamilyDef = $family; Product = $product; Year = $year; Title = $title
                Version = $fileVersion; Root = $hint.Path; Exe = $exe; Slug = $slug
                References = $api.Refs; Missing = $api.Missing; Notes = $api.Notes; DetectedBy = $hint.Source
                Buildable = ($api.Missing.Count -eq 0)
            }))
            break
        }
    }
    # Two installs can share a title (for example two folders for the same release): keep slugs unique.
    $result = @($found | Sort-Object Family, Year, Root)
    $slugCount = @{}
    foreach ($c in $result) {
        if ($slugCount.ContainsKey($c.Slug)) {
            $slugCount[$c.Slug]++
            $c.Slug = $c.Slug + '_' + $slugCount[$c.Slug]
        } else { $slugCount[$c.Slug] = 1 }
    }
    return $result
}

# ---------------------------------------------------------------------------------------
# Target framework: read it from the installation, or report that it is unconfirmed
# ---------------------------------------------------------------------------------------

function Get-TposTargetEvidence {
    param($Cad)
    $items = New-Object System.Collections.ArrayList   # @{ Source; Value; Strong; Note }
    $exeBase = [IO.Path]::GetFileNameWithoutExtension($Cad.Exe)
    $matchBases = @($exeBase) + @($Cad.References | ForEach-Object { [IO.Path]::GetFileNameWithoutExtension($_) })

    # 1. Runtime configuration files that belong to the host executable or its API assemblies.
    foreach ($base in $matchBases) {
        $rc = Join-Path $Cad.Root ($base + '.runtimeconfig.json')
        if (Test-Path -LiteralPath $rc -PathType Leaf) {
            try {
                $json = Get-Content -LiteralPath $rc -Raw | ConvertFrom-Json
                $opts = $json.runtimeOptions
                $tfm = $null
                if ($opts -and $opts.PSObject.Properties['tfm'] -and $opts.tfm) {
                    $m = [regex]::Match([string]$opts.tfm, '^net(\d+)\.(\d+)$')
                    if ($m.Success -and [int]$m.Groups[1].Value -ge 5) { $tfm = ('net{0}.{1}-windows' -f $m.Groups[1].Value, $m.Groups[2].Value) }
                }
                if (-not $tfm -and $opts) {
                    $frameworks = @()
                    if ($opts.PSObject.Properties['framework'] -and $opts.framework) { $frameworks += $opts.framework }
                    if ($opts.PSObject.Properties['frameworks'] -and $opts.frameworks) { $frameworks += $opts.frameworks }
                    foreach ($fw in $frameworks) {
                        if ($fw.name -in @('Microsoft.NETCore.App', 'Microsoft.WindowsDesktop.App') -and $fw.version) {
                            $tfm = ('net{0}.{1}-windows' -f ([int]([string]$fw.version).Split('.')[0]), 0)
                            break
                        }
                    }
                }
                if ($tfm) { [void]$items.Add(@{ Source = ('runtime configuration ' + (Split-Path -Leaf $rc)); Value = $tfm; Strong = $true; Note = '' }) }
            } catch { [void]$items.Add(@{ Source = (Split-Path -Leaf $rc); Value = $null; Strong = $false; Note = 'unreadable: ' + $_.Exception.Message }) }
        }
        $deps = Join-Path $Cad.Root ($base + '.deps.json')
        if (Test-Path -LiteralPath $deps -PathType Leaf) {
            try {
                $json = Get-Content -LiteralPath $deps -Raw | ConvertFrom-Json
                if ($json.runtimeTarget -and $json.runtimeTarget.name) {
                    $tfm = ConvertTo-TposTfm (([string]$json.runtimeTarget.name -split '/')[0])
                    if ($tfm) { [void]$items.Add(@{ Source = ('dependency manifest ' + (Split-Path -Leaf $deps)); Value = $tfm; Strong = $true; Note = '' }) }
                }
            } catch { }
        }
    }

    # 2. The executable's own .NET Framework startup configuration (supportedRuntime sku).
    $exeConfig = $Cad.Exe + '.config'
    if (Test-Path -LiteralPath $exeConfig -PathType Leaf) {
        try {
            [xml]$xml = Get-Content -LiteralPath $exeConfig -Raw
            $best = $null
            foreach ($node in @($xml.SelectNodes('//supportedRuntime'))) {
                $sku = $node.GetAttribute('sku')
                if ($sku) {
                    $tfm = ConvertTo-TposTfm $sku
                    if ($tfm) {
                        $info = Get-TposTfmInfo $tfm
                        if ($info -and (-not $best -or $info.Rank -gt (Get-TposTfmInfo $best).Rank)) { $best = $tfm }
                    }
                }
            }
            if ($best) { [void]$items.Add(@{ Source = ('startup configuration ' + (Split-Path -Leaf $exeConfig)); Value = $best; Strong = $true; Note = '' }) }
            else { [void]$items.Add(@{ Source = ('startup configuration ' + (Split-Path -Leaf $exeConfig)); Value = $null; Strong = $false; Note = 'no supportedRuntime sku, so no exact .NET Framework version is stated' }) }
        } catch { }
    }

    # 3. The host's own managed API assemblies: the framework they were built for, and the CLR they need.
    $clr = New-Object System.Collections.ArrayList
    $apiTfms = New-Object System.Collections.ArrayList
    foreach ($ref in $Cad.References) {
        $pe = Read-TposPe -Path $ref -Deep
        $name = Split-Path -Leaf $ref
        if (-not $pe.IsManaged) { [void]$items.Add(@{ Source = $name; Value = $null; Strong = $false; Note = 'not a managed assembly or unreadable: ' + $pe.Error }); continue }
        if ($pe.ClrVersion -and -not $clr.Contains($pe.ClrVersion)) { [void]$clr.Add($pe.ClrVersion) }
        if ($pe.TargetFrameworks.Count -gt 0) {
            $tfm = ConvertTo-TposTfm $pe.TargetFrameworks[0]
            [void]$items.Add(@{ Source = ('API assembly ' + $name + ' (TargetFramework attribute ' + $pe.TargetFrameworks[0] + ')'); Value = $tfm; Strong = $false; Note = '' })
            if ($tfm) { [void]$apiTfms.Add($tfm) }
        } else {
            [void]$items.Add(@{ Source = ('API assembly ' + $name); Value = $null; Strong = $false; Note = ('no TargetFramework attribute; built for CLR ' + $pe.ClrVersion + $(if (-not $pe.IsIlOnly) { ' (mixed-mode C++/CLI)' } else { '' })) })
        }
    }

    $strong = @($items | Where-Object { $_.Strong -and $_.Value } | ForEach-Object { $_.Value } | Select-Object -Unique)
    $apiMax = $null
    $apiInfos = @($apiTfms | Select-Object -Unique | ForEach-Object { Get-TposTfmInfo $_ } | Where-Object { $_ })
    if ($apiInfos.Count -gt 0) {
        $families = @($apiInfos | ForEach-Object { $_.Modern } | Select-Object -Unique)
        if ($families.Count -gt 1) { $apiMax = 'CONFLICT' }
        else { $apiMax = ($apiInfos | Sort-Object Rank -Descending | Select-Object -First 1).Tfm }
    }

    $status = 'Unconfirmed'; $tfmOut = $null; $reason = ''
    if ($strong.Count -gt 1) {
        $status = 'Conflict'; $reason = 'the installation states more than one target: ' + ($strong -join ', ')
    } elseif ($apiMax -eq 'CONFLICT') {
        $status = 'Conflict'; $reason = 'the API assemblies were built for different runtime families'
    } elseif ($strong.Count -eq 1) {
        $tfmOut = $strong[0]; $status = 'Confirmed'; $reason = 'stated by the installation''s own runtime configuration'
        if ($apiMax) {
            $a = Get-TposTfmInfo $apiMax; $s = Get-TposTfmInfo $tfmOut
            if ($a.Modern -ne $s.Modern -or $a.Rank -gt $s.Rank) {
                $status = 'Conflict'; $tfmOut = $null
                $reason = "the runtime configuration says $($strong[0]) but the host API assemblies were built for $apiMax"
            }
        }
    } elseif ($apiMax) {
        $tfmOut = $apiMax; $status = 'Confirmed'
        $reason = 'read from the TargetFramework attribute of the host''s own API assemblies (the CAD runs at least this framework)'
    }
    return New-Object psobject -Property @{
        Status = $status; Tfm = $tfmOut; Reason = $reason; Items = @($items); ClrVersions = @($clr)
    }
}

function Test-TposTfmAgainstEvidence {
    # Checks a person-supplied target against what the API assemblies prove. Returns an error string or $null.
    param([string]$Tfm, $Evidence)
    $info = Get-TposTfmInfo $Tfm
    if (-not $info) { return "'$Tfm' is not a supported target (examples: net35, net40, net45, net46, net47, net472, net48, net8.0-windows, net10.0-windows)." }
    $clr = @($Evidence.ClrVersions)
    if ($clr.Count -gt 0 -and ($clr | Where-Object { $_ -like 'v2.*' }).Count -eq $clr.Count) {
        if ($info.Modern -or $info.Rank -gt 350) { return "The host API assemblies were built for CLR $($clr -join ', ') (.NET Framework 2.0-3.5 era). A $Tfm plugin cannot load into that host; use net35." }
    }
    foreach ($item in $Evidence.Items) {
        if ($item.Value -and -not $item.Strong) {
            $a = Get-TposTfmInfo $item.Value
            if ($a -and $a.Modern -ne $info.Modern) { return "The host API assemblies target $($item.Value), a different runtime family than $Tfm." }
            if ($a -and -not $a.Modern -and $info.Rank -lt $a.Rank) { return "The host API assemblies target $($item.Value); $Tfm is lower, so referencing them could fail." }
            if ($a -and $a.Modern -and $info.Rank -lt $a.Rank) { return "The host API assemblies target $($item.Value); $Tfm is lower, so referencing them could fail." }
        }
    }
    return $null
}

# ---------------------------------------------------------------------------------------
# Toolchain: installed .NET runtimes are NOT the same as the SDK / compiler needed to build
# ---------------------------------------------------------------------------------------

function Find-TposDotnet {
    param([string]$Override)
    if ($Override) { if (Test-Path -LiteralPath $Override -PathType Leaf) { return $Override } else { return $null } }
    $cmd = Get-Command dotnet -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    foreach ($root in @($env:DOTNET_ROOT, (Join-Path $env:ProgramFiles 'dotnet'))) {
        if ($root) { $p = Join-Path $root 'dotnet.exe'; if (Test-Path -LiteralPath $p -PathType Leaf) { return $p } }
    }
    return $null
}

function Get-TposDotnetInfo {
    param([string]$Override)
    $exe = Find-TposDotnet $Override
    $info = New-Object psobject -Property @{ Exe = $exe; Root = $null; Sdks = @(); Runtimes = @() }
    if (-not $exe) { return $info }
    $info.Root = Split-Path -Parent (Resolve-Path -LiteralPath $exe).Path
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try {
        $sdkLines = @(& $exe --list-sdks 2>$null)
        $rtLines = @(& $exe --list-runtimes 2>$null)
    } finally { $ErrorActionPreference = $old }
    $info.Sdks = @($sdkLines | ForEach-Object { if ([string]$_ -match '^(\S+)\s+\[(.+)\]$') { New-Object psobject -Property @{ Version = $Matches[1]; Path = $Matches[2] } } })
    $info.Runtimes = @($rtLines | ForEach-Object { if ([string]$_ -match '^(\S+)\s+(\S+)\s+\[(.+)\]$') { New-Object psobject -Property @{ Name = $Matches[1]; Version = $Matches[2]; Path = $Matches[3] } } })
    return $info
}

function Get-TposNetFxRelease {
    # Installed .NET Framework 4.x runtime (this lets code RUN; it does not provide a targeting pack).
    if (-not (Test-TposWindows)) { return $null }
    $p = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' -ErrorAction SilentlyContinue
    if (-not $p -or -not $p.Release) { return $null }
    $release = [int]$p.Release
    $map = @(@(533320, '4.8.1'), @(528040, '4.8'), @(461808, '4.7.2'), @(461308, '4.7.1'), @(460798, '4.7'), @(394802, '4.6.2'), @(394254, '4.6.1'), @(393295, '4.6'), @(379893, '4.5.2'), @(378758, '4.5.1'), @(378389, '4.5'))
    foreach ($row in $map) { if ($release -ge $row[0]) { return New-Object psobject -Property @{ Release = $release; Version = $row[1] } } }
    return New-Object psobject -Property @{ Release = $release; Version = 'unknown' }
}

function Get-TposNetFxDirectory {
    param([string]$Leaf)   # e.g. 'v4.0.30319'
    $windir = $env:WINDIR
    if (-not $windir) { return $null }
    foreach ($arch in @('Framework64', 'Framework')) {
        $p = Join-Path (Join-Path (Join-Path $windir 'Microsoft.NET') $arch) $Leaf
        if (Test-Path -LiteralPath $p -PathType Container) { return $p }
    }
    return $null
}

function Get-TposFrameworkReferences {
    # Returns the framework reference assemblies for a .NET Framework target.
    # Source is 'targeting pack' (exact) or 'runtime' (only when the caller explicitly allows it).
    param([string]$Tfm, [string]$OverrideDirectory, [switch]$AllowRuntimeFallback)
    $names = @('mscorlib.dll', 'System.dll', 'System.Core.dll', 'System.Windows.Forms.dll', 'System.Drawing.dll')
    $extra = @('System.Data.dll', 'System.Xml.dll', 'System.Xml.Linq.dll', 'System.Configuration.dll', 'PresentationCore.dll', 'PresentationFramework.dll', 'WindowsBase.dll', 'System.Xaml.dll', 'WindowsFormsIntegration.dll')
    $leaf = switch ($Tfm) {
        'net35' { 'v3.5' } 'net40' { 'v4.0' } 'net45' { 'v4.5' } 'net451' { 'v4.5.1' } 'net452' { 'v4.5.2' }
        'net46' { 'v4.6' } 'net461' { 'v4.6.1' } 'net462' { 'v4.6.2' } 'net47' { 'v4.7' } 'net471' { 'v4.7.1' }
        'net472' { 'v4.7.2' } 'net48' { 'v4.8' } 'net481' { 'v4.8.1' } default { $null }
    }
    if (-not $leaf -and -not $OverrideDirectory) { throw "No .NET Framework reference-pack mapping exists for $Tfm." }

    $roots = New-Object System.Collections.ArrayList
    if ($OverrideDirectory) { [void]$roots.Add($OverrideDirectory) }
    else {
        foreach ($pf in @([Environment]::GetFolderPath('ProgramFilesX86'), [Environment]::GetFolderPath('ProgramFiles'))) {
            if ($pf) { [void]$roots.Add((Join-Path $pf ('Reference Assemblies\Microsoft\Framework\.NETFramework\' + $leaf))) }
        }
    }
    foreach ($root in $roots) {
        if (-not (Test-Path -LiteralPath (Join-Path $root 'System.dll') -PathType Leaf)) { continue }
        $refs = New-Object System.Collections.ArrayList
        foreach ($n in ($names + $extra)) {
            $p = Join-Path $root $n
            if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { $p = Join-Path (Join-Path $root 'WPF') $n }
            if (Test-Path -LiteralPath $p -PathType Leaf) { [void]$refs.Add($p) }
        }
        if (@($names | Where-Object { $n = $_; $refs | Where-Object { (Split-Path -Leaf $_) -eq $n } }).Count -eq $names.Count) {
            $label = if ($OverrideDirectory) { 'user-supplied reference directory' } else { 'targeting pack' }
            return New-Object psobject -Property @{ Refs = @($refs); Source = $label; Detail = $root }
        }
    }

    if ($Tfm -eq 'net35') {
        # 3.5 = CLR 2.0 base assemblies plus the 3.5 System.Core reference assembly.
        $legacy = Get-TposNetFxDirectory 'v2.0.50727'
        $core = $null
        foreach ($pf in @([Environment]::GetFolderPath('ProgramFilesX86'), [Environment]::GetFolderPath('ProgramFiles'))) {
            if ($pf) { $c = Join-Path $pf 'Reference Assemblies\Microsoft\Framework\v3.5\System.Core.dll'; if (Test-Path -LiteralPath $c) { $core = $c; break } }
        }
        if ($legacy -and $core -and $AllowRuntimeFallback) {
            $refs = @('mscorlib.dll', 'System.dll', 'System.Windows.Forms.dll', 'System.Drawing.dll') | ForEach-Object { Join-Path $legacy $_ }
            $refs = @($refs | Where-Object { Test-Path -LiteralPath $_ }) + @($core)
            if ($refs.Count -ge 5) { return New-Object psobject -Property @{ Refs = $refs; Source = 'runtime'; Detail = "$legacy + $core" } }
        }
        return $null
    }
    if ($AllowRuntimeFallback) {
        $dir = Get-TposNetFxDirectory 'v4.0.30319'
        if ($dir) {
            $refs = New-Object System.Collections.ArrayList
            foreach ($n in ($names + $extra)) {
                $p = Join-Path $dir $n
                if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { $p = Join-Path (Join-Path $dir 'WPF') $n }
                if (Test-Path -LiteralPath $p -PathType Leaf) { [void]$refs.Add($p) }
            }
            if ($refs.Count -ge 5) { return New-Object psobject -Property @{ Refs = @($refs); Source = 'runtime'; Detail = $dir } }
        }
    }
    return $null
}

# ---------------------------------------------------------------------------------------
# Adapter / output checks
# ---------------------------------------------------------------------------------------

function Test-TposAdapterSource {
    # The adapter must use exactly the managed namespaces of the selected family.
    param([string]$Path, $Family)
    $text = [IO.File]::ReadAllText($Path)
    $problems = New-Object System.Collections.ArrayList
    foreach ($ns in $Family.HostNamespaces) {
        if ($text -notmatch ('using\s+' + [regex]::Escape($ns) + '\.')) { [void]$problems.Add("adapter does not use namespace $ns") }
    }
    foreach ($ns in $script:HostNamespaceRoots) {
        if ($Family.HostNamespaces -contains $ns) { continue }
        if ($text -match ('(?m)^\s*using\s+' + [regex]::Escape($ns) + '[\.;]')) { [void]$problems.Add("adapter uses foreign namespace $ns") }
    }
    return @($problems)
}

function Test-TposBuiltAssembly {
    # Confirms the DLL that was just produced is bound to this family's API and nobody else's.
    param([string]$Path, $Cad, [string]$Tfm, [string]$Platform)
    $problems = New-Object System.Collections.ArrayList
    $pe = Read-TposPe -Path $Path -Deep
    if (-not $pe.IsManaged) { [void]$problems.Add('output is not a managed assembly'); return @($problems) }
    if ($Platform -and $pe.Machine -ne $Platform -and -not ($Platform -eq 'x64' -and $pe.Machine -eq 'x64')) {
        [void]$problems.Add("output machine type is $($pe.Machine), expected $Platform")
    }
    $text = [Text.Encoding]::GetEncoding(28591).GetString([IO.File]::ReadAllBytes($Path))
    foreach ($ns in $Cad.FamilyDef.HostNamespaces) {
        if ($text.IndexOf($ns + '.', [StringComparison]::Ordinal) -lt 0) { [void]$problems.Add("output does not reference $ns") }
    }
    foreach ($ns in $script:HostNamespaceRoots) {
        if ($Cad.FamilyDef.HostNamespaces -contains $ns) { continue }
        if ($text.IndexOf($ns + '.', [StringComparison]::Ordinal) -ge 0) { [void]$problems.Add("output references another CAD's namespace $ns") }
    }
    $info = Get-TposTfmInfo $Tfm
    if ($info -and $info.Modern) {
        $want = '.NETCoreApp,Version=v{0}.{1}' -f $info.Major, (($Tfm -split '[\.-]')[1])
        if (@($pe.TargetFrameworks) -notcontains $want) { [void]$problems.Add("output TargetFramework attribute is '$(@($pe.TargetFrameworks) -join ',')', expected '$want'") }
    }
    return @($problems)
}

function Get-TposMissingAssemblyFromOutput {
    # Parses CS0012 ("type is defined in an assembly that is not referenced") for the assembly simple name.
    param([string[]]$Output)
    $names = New-Object System.Collections.ArrayList
    foreach ($line in $Output) {
        $m = [regex]::Match([string]$line, "error CS0012:.*?reference to assembly '([^',]+)")
        if ($m.Success -and -not $names.Contains($m.Groups[1].Value)) { [void]$names.Add($m.Groups[1].Value) }
    }
    return @($names)
}

# ---------------------------------------------------------------------------------------
# Build
# ---------------------------------------------------------------------------------------

function XmlEscapeTpos {
    param([string]$Value)
    return [System.Security.SecurityElement]::Escape($Value)
}

function Write-TposLines {
    param([string]$Path, [string[]]$Lines)
    [IO.File]::WriteAllLines($Path, $Lines, (New-Object Text.UTF8Encoding($true)))
}

function Find-TposMissingReference {
    param([string]$SimpleName, $Cad, [string[]]$SearchDirectories)
    foreach ($dir in (@($Cad.Root) + $SearchDirectories)) {
        if (-not $dir) { continue }
        $p = Join-Path $dir ($SimpleName + '.dll')
        if (Test-Path -LiteralPath $p -PathType Leaf) { return $p }
    }
    return $null
}

function Invoke-TposBuild {
    param(
        [Parameter(Mandatory = $true)]$Cad,
        [Parameter(Mandatory = $true)][string]$Tfm,
        [Parameter(Mandatory = $true)][string]$TfmOrigin,
        [Parameter(Mandatory = $true)][string]$PackageRoot,
        [string]$OutputRoot,
        [string]$DotnetOverride,
        [string]$CompilerOverride,
        [string]$FrameworkReferenceDirectory,
        [switch]$AllowRuntimeFallback
    )
    $family = $Cad.FamilyDef
    $source = Join-Path $PackageRoot $family.Source
    if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw "The source adapter for $($Cad.Family) is missing: $source" }
    $adapterProblems = Test-TposAdapterSource $source $family
    if ($adapterProblems.Count -gt 0) { throw ("The adapter $source does not match $($Cad.Family): " + ($adapterProblems -join '; ')) }
    if ($Cad.Missing.Count -gt 0) { throw ("Missing API files: " + ($Cad.Missing -join ', ')) }

    $exePe = Read-TposPe -Path $Cad.Exe
    if (-not $exePe.IsPe) { throw "Cannot read the CAD executable to determine its bitness: $($Cad.Exe) ($($exePe.Error))" }
    if ($exePe.Machine -ne 'x64' -and $exePe.Machine -ne 'x86') {
        throw "The CAD executable is $($exePe.Machine); this builder supports x64 and x86 hosts only."
    }
    $platform = $exePe.Machine
    $tfmInfo = Get-TposTfmInfo $Tfm
    if (-not $tfmInfo) { throw "Unsupported target framework '$Tfm'." }

    $buildRoot = if ($OutputRoot) { $OutputRoot } else { Join-Path $PackageRoot 'build' }
    New-Item -ItemType Directory -Force -Path $buildRoot | Out-Null
    $buildDir = Join-Path $buildRoot $Cad.Slug
    $fullBuild = Get-TposNormalPath $buildDir
    $buildPrefix = (Get-TposNormalPath $buildRoot).TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
    if (-not $fullBuild.StartsWith($buildPrefix, [StringComparison]::OrdinalIgnoreCase)) { throw 'Refusing to clean a folder outside the selected output root.' }
    if (Test-Path -LiteralPath $buildDir) { Remove-Item -LiteralPath $buildDir -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $buildDir | Out-Null

    $assemblyName = 'TPOS_' + $Cad.Slug
    $outputPath = Join-Path $buildDir ($assemblyName + '.dll')
    $hostRefs = @($Cad.References)
    $extraRefs = New-Object System.Collections.ArrayList
    $compilerDescription = ''
    $frameworkDescription = ''
    $output = @()
    $ok = $false
    $buildWarnings = New-Object System.Collections.ArrayList

    if ($tfmInfo.Modern) {
        $dotnet = Get-TposDotnetInfo $DotnetOverride
        if (-not $dotnet.Exe) {
            throw "Target $Tfm needs the .NET SDK (dotnet), which was not found. A .NET $($tfmInfo.Major) runtime lets the CAD run but cannot compile; install the .NET $($tfmInfo.Major) SDK from https://dotnet.microsoft.com/download/dotnet/$($tfmInfo.Major).0 and run this script again."
        }
        $sdkOk = @($dotnet.Sdks | Where-Object { [int]($_.Version.Split('.')[0]) -ge $tfmInfo.Major })
        if ($sdkOk.Count -eq 0) {
            $rtOk = @($dotnet.Runtimes | Where-Object { $_.Version -like "$($tfmInfo.Major).*" })
            $msg = "Target $Tfm needs a .NET SDK of version $($tfmInfo.Major) or newer to compile. Installed SDKs: " + $(if ($dotnet.Sdks.Count) { ($dotnet.Sdks | ForEach-Object { $_.Version }) -join ', ' } else { 'none' }) + '.'
            if ($rtOk.Count -gt 0) { $msg += " A .NET $($tfmInfo.Major) runtime is installed, but a runtime only runs programs; it cannot build one." }
            throw ($msg + " Install the .NET $($tfmInfo.Major) SDK (https://dotnet.microsoft.com/download/dotnet/$($tfmInfo.Major).0) and run this script again.")
        }
        $sdkBest = $sdkOk | Sort-Object { [version](($_.Version -split '-')[0]) } | Select-Object -First 1
        $compilerDescription = "dotnet SDK $($sdkBest.Version) ($($dotnet.Exe))"
        $frameworkDescription = "Microsoft.NETCore.App.Ref / Microsoft.WindowsDesktop.App.Ref $($tfmInfo.Major).x (SDK targeting packs)"
        $projectPath = Join-Path $buildDir ($assemblyName + '.csproj')
        for ($attempt = 1; $attempt -le 4; $attempt++) {
            $referenceXml = ''
            foreach ($ref in ($hostRefs + @($extraRefs))) {
                $referenceXml += ('    <Reference Include="{0}"><HintPath>{1}</HintPath><Private>false</Private></Reference>' -f (XmlEscapeTpos ([IO.Path]::GetFileNameWithoutExtension($ref))), (XmlEscapeTpos $ref)) + "`r`n"
            }
            $project = @"
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>$Tfm</TargetFramework>
    <UseWindowsForms>true</UseWindowsForms>
    <UseWPF>true</UseWPF>
    <EnableWindowsTargeting>true</EnableWindowsTargeting>
    <OutputType>Library</OutputType>
    <AssemblyName>$assemblyName</AssemblyName>
    <PlatformTarget>$platform</PlatformTarget>
    <LangVersion>latest</LangVersion>
    <Nullable>disable</Nullable>
    <ImplicitUsings>disable</ImplicitUsings>
    <EnableDefaultCompileItems>false</EnableDefaultCompileItems>
    <GenerateAssemblyInfo>false</GenerateAssemblyInfo>
    <SatelliteResourceLanguages>en</SatelliteResourceLanguages>
  </PropertyGroup>
  <ItemGroup>
    <Compile Include="$(XmlEscapeTpos $source)" />
$referenceXml  </ItemGroup>
</Project>
"@
            Write-TposLines $projectPath ($project -split "`r?`n")
            Write-Host "Building $($Cad.Title) against its installed API assemblies for $Tfm (attempt $attempt)..." -ForegroundColor Cyan
            $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
            try {
                $output = @(& $dotnet.Exe build $projectPath --configuration Release --verbosity minimal --nologo --output $buildDir "-p:RestoreIgnoreFailedSources=true" 2>&1 | ForEach-Object { [string]$_ })
                $exit = $LASTEXITCODE
            } finally { $ErrorActionPreference = $old }
            $output | ForEach-Object { Write-Host $_ }
            if ($exit -eq 0) { $ok = $true; break }
            $missingNames = @(Get-TposMissingAssemblyFromOutput $output | Where-Object { $n = $_; -not (@($hostRefs) + @($extraRefs) | Where-Object { [IO.Path]::GetFileNameWithoutExtension($_) -eq $n }) })
            $added = $false
            foreach ($n in $missingNames) {
                $p = Find-TposMissingReference $n $Cad @()
                if ($p) { [void]$extraRefs.Add($p); $added = $true; Write-Host "Adding $p (the compiler reported it as a missing reference of the host API)." -ForegroundColor Yellow }
            }
            if (-not $added) { break }
        }
    } else {
        $csc = $CompilerOverride
        if (-not $csc) {
            $fx = Get-TposNetFxDirectory 'v4.0.30319'
            if ($fx) { $candidate = Join-Path $fx 'csc.exe'; if (Test-Path -LiteralPath $candidate) { $csc = $candidate } }
        }
        if (-not $csc -or -not (Test-Path -LiteralPath $csc)) {
            throw 'The .NET Framework C# compiler (csc.exe, normally in C:\Windows\Microsoft.NET\Framework64\v4.0.30319) was not found. It is part of the installed .NET Framework 4.x runtime; repair/enable .NET Framework 4.x, or pass -CompilerPath.'
        }
        $fxRefs = Get-TposFrameworkReferences -Tfm $Tfm -OverrideDirectory $FrameworkReferenceDirectory -AllowRuntimeFallback:$AllowRuntimeFallback
        if (-not $fxRefs) {
            $rel = Get-TposNetFxRelease
            $have = if ($rel) { "The installed .NET Framework runtime is $($rel.Version); a runtime lets programs run but does not contain the reference assemblies for $Tfm." } else { 'No .NET Framework runtime release was found in the registry.' }
            throw "The $Tfm reference assemblies (targeting pack / Developer Pack) are not installed. $have Install the '.NET Framework $(($Tfm -replace '^net','').ToCharArray() -join '.') Developer Pack' (or the matching Visual Studio Build Tools targeting pack), or pass -AllowRuntimeReferenceFallback to compile against the installed 4.x runtime assemblies instead (the build record will say so), or pass -FrameworkReferenceDirectory."
        }
        if ($fxRefs.Source -eq 'runtime') {
            [void]$buildWarnings.Add("No $Tfm targeting pack installed: compiled against the installed .NET Framework runtime assemblies ($($fxRefs.Detail)).")
            Write-Warning "No $Tfm targeting pack found. Compiling against the installed .NET Framework runtime assemblies ($($fxRefs.Detail)) because -AllowRuntimeReferenceFallback was given."
        }
        $compilerDescription = "$csc"
        $frameworkDescription = "$($fxRefs.Source): $($fxRefs.Detail)"
        $rspPath = Join-Path $buildDir ($assemblyName + '.rsp')
        for ($attempt = 1; $attempt -le 4; $attempt++) {
            $lines = @('/nologo', '/nostdlib+', '/target:library', "/platform:$platform", '/langversion:3', '/codepage:65001', '/optimize+', '/debug:pdbonly', ('/out:"{0}"' -f $outputPath))
            foreach ($ref in (@($fxRefs.Refs) + $hostRefs + @($extraRefs))) { $lines += ('/reference:"{0}"' -f $ref) }
            $lines += ('"{0}"' -f $source)
            Write-TposLines $rspPath $lines
            Write-Host "Building $($Cad.Title) against its installed API assemblies for $Tfm (attempt $attempt)..." -ForegroundColor Cyan
            $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
            try {
                $output = @(& $csc /noconfig ("@" + $rspPath) 2>&1 | ForEach-Object { [string]$_ })
                $exit = $LASTEXITCODE
            } finally { $ErrorActionPreference = $old }
            $output | ForEach-Object { Write-Host $_ }
            if ($exit -eq 0) { $ok = $true; break }
            $missingNames = @(Get-TposMissingAssemblyFromOutput $output | Where-Object { $n = $_; -not (@($fxRefs.Refs) + $hostRefs + @($extraRefs) | Where-Object { [IO.Path]::GetFileNameWithoutExtension($_) -eq $n }) })
            $added = $false
            foreach ($n in $missingNames) {
                $p = Find-TposMissingReference $n $Cad @($fxRefs.Detail)
                if ($p) { [void]$extraRefs.Add($p); $added = $true; Write-Host "Adding $p (the compiler reported it as a missing reference of the host API)." -ForegroundColor Yellow }
            }
            if (-not $added) { break }
        }
    }

    if (-not $ok) {
        $hasCompilerErrors = @($output | Where-Object { $_ -match 'error CS\d+' }).Count -gt 0
        $toolErrors = @($output | Where-Object { $_ -match 'error (NU|MSB|NETSDK)\d+' } | Select-Object -First 3)
        if (-not $hasCompilerErrors -and $toolErrors.Count -gt 0) {
            throw ("The build failed before compiling, in the build tooling (not in the adapter): " + ($toolErrors -join ' | ') +
                " For a .NET 5+ target this usually means the SDK's targeting packs (Microsoft.NETCore.App.Ref / Microsoft.WindowsDesktop.App.Ref) are not on this PC and could not be downloaded from NuGet. Use a Windows .NET SDK of the same major version as the target (it bundles them), or allow access to nuget.org.")
        }
        throw ("Compilation failed. The adapter " + $family.Source + " uses API members that this installation's assemblies do not provide, or a reference is missing. Nothing was substituted and no DLL was produced. The compiler messages above list the exact members.")
    }
    foreach ($line in $output) { if ([string]$line -match 'warning [A-Za-z]+\d+') { [void]$buildWarnings.Add([string]$line) } }
    if (-not (Test-Path -LiteralPath $outputPath -PathType Leaf)) { throw "The compiler reported success but did not produce $outputPath" }
    $problems = Test-TposBuiltAssembly -Path $outputPath -Cad $Cad -Tfm $Tfm -Platform $platform
    if ($problems.Count -gt 0) {
        Remove-Item -LiteralPath $outputPath -Force
        throw ('The produced DLL failed verification and was removed: ' + ($problems -join '; '))
    }

    $lspPath = $null; $lspError = ''
    try { $lspPath = New-TposAutoloadLsp -Cad $Cad -DllPath $outputPath }
    catch { $lspError = $_.Exception.Message; [void]$buildWarnings.Add('The .lsp loader could not be written: ' + $lspError) }

    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add('TPOS build record')
    [void]$lines.Add('Built: ' + (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'))
    [void]$lines.Add('CAD product: ' + $Cad.Title)
    [void]$lines.Add('Detected version: ' + $Cad.Version)
    [void]$lines.Add('Install path: ' + $Cad.Root)
    [void]$lines.Add('Executable: ' + $Cad.Exe + ' (' + $platform + ')')
    [void]$lines.Add('Detected by: ' + $Cad.DetectedBy)
    [void]$lines.Add('Adapter source: ' + $source + '  SHA256 ' + (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash)
    [void]$lines.Add('API reference files (all taken from this installation):')
    foreach ($ref in ($hostRefs + @($extraRefs))) {
        [void]$lines.Add('  ' + $ref + '  version ' + (Get-Item -LiteralPath $ref).VersionInfo.FileVersion + '  SHA256 ' + (Get-FileHash -LiteralPath $ref -Algorithm SHA256).Hash)
    }
    if ($extraRefs.Count -gt 0) { [void]$lines.Add('  (the last ' + $extraRefs.Count + ' were added automatically after the compiler reported them as missing)') }
    [void]$lines.Add('Target framework: ' + $Tfm)
    [void]$lines.Add('  Origin: ' + $TfmOrigin)
    [void]$lines.Add('Platform: ' + $platform)
    [void]$lines.Add('Compiler / SDK: ' + $compilerDescription)
    [void]$lines.Add('Framework references: ' + $frameworkDescription)
    [void]$lines.Add('Output DLL: ' + $outputPath + '  SHA256 ' + (Get-FileHash -LiteralPath $outputPath -Algorithm SHA256).Hash)
    [void]$lines.Add('AutoLISP loader: ' + $(if ($lspPath) { $lspPath } else { '(not written: ' + $lspError + ')' }))
    [void]$lines.Add('Verification:')
    [void]$lines.Add('  Compiled against this installation''s own API assemblies: YES')
    [void]$lines.Add('  DLL references only this family''s namespaces (' + ($family.HostNamespaces -join ', ') + '): YES')
    [void]$lines.Add('  Loaded and run inside the CAD: NOT TESTED by this script. Use NETLOAD, then run TPOSUI.')
    $infoPath = Join-Path $buildDir 'BuildInfo.txt'
    Write-TposLines $infoPath @($lines)
    return New-Object psobject -Property @{ Dll = $outputPath; Lsp = $lspPath; Info = $infoPath; Platform = $platform; Compiler = $compilerDescription; ExtraReferences = @($extraRefs); Warnings = @($buildWarnings | Select-Object -Unique) }
}

# ---------------------------------------------------------------------------------------
# Remembered answers (so a target you entered once is not asked for again)
# ---------------------------------------------------------------------------------------

function Get-TposTargetKey {
    param($Cad)
    return ($Cad.Title + ' | ' + $Cad.Version)
}

function Get-TposSavedTarget {
    # Looks up Config\Targets.json by "Title | Version", then by Title, then by slug (e.g. ZWCAD_MFG_2026).
    param([string]$PackageRoot, $Cad)
    $file = Join-Path (Join-Path $PackageRoot 'Config') 'Targets.json'
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { return $null }
    try {
        $json = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json
        foreach ($key in @((Get-TposTargetKey $Cad), $Cad.Title, $Cad.Slug)) {
            $prop = $json.PSObject.Properties[$key]
            if ($prop) { $t = Resolve-TposTfmInput ([string]$prop.Value); if ($t) { return $t } }
        }
    } catch { }
    return $null
}

function Save-TposTarget {
    param([string]$PackageRoot, $Cad, [string]$Tfm)
    $dir = Join-Path $PackageRoot 'Config'
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $file = Join-Path $dir 'Targets.json'
    $table = @{}
    if (Test-Path -LiteralPath $file -PathType Leaf) {
        try { foreach ($p in (Get-Content -LiteralPath $file -Raw | ConvertFrom-Json).PSObject.Properties) { $table[$p.Name] = [string]$p.Value } } catch { }
    }
    $table[(Get-TposTargetKey $Cad)] = $Tfm
    Write-TposLines $file @(($table | ConvertTo-Json) -split "`r?`n")
}

function Get-TposDefaultTarget {
    # Last-resort defaults used only when the installation states nothing and Config\Targets.json has no entry.
    # They are NOT confirmed by the installation; the build record says so.
    param($Cad, $Evidence)
    $y = $Cad.Year
    if ($Cad.Family -eq 'ZWCAD' -and $y -eq 2024) { return @{ Tfm = 'net48'; Why = 'built-in default for ZWCAD 2024' } }
    if ($Cad.Family -eq 'ZWCAD' -and ($y -eq 2025 -or $y -eq 2026)) { return @{ Tfm = 'net47'; Why = "built-in default for ZWCAD $y (ZWCAD.NetApi package for that release targets net47)" } }
    if ($Cad.Family -eq 'progeCAD' -and $y -eq 2026) { return @{ Tfm = 'net48'; Why = 'built-in default for progeCAD 2026' } }
    $clr = @($Evidence.ClrVersions)
    if ($clr.Count -gt 0 -and ($clr | Where-Object { $_ -like 'v2.*' }).Count -eq $clr.Count) { return @{ Tfm = 'net35'; Why = 'fallback: API assemblies need CLR 2.0, so .NET 3.5 is the only possible target' } }
    if ($clr.Count -gt 0) { return @{ Tfm = 'net40'; Why = 'fallback: lowest .NET Framework 4.x target (CLR 4.0.30319); loads on every 4.x runtime, the adapter uses nothing newer' } }
    return $null
}

# ---------------------------------------------------------------------------------------
# AutoLISP loader written next to each built DLL
# ---------------------------------------------------------------------------------------

function ConvertTo-TposLispString {
    # AutoLISP string body: forward slashes, escaped quotes, non-ASCII as \U+XXXX so the file stays pure ASCII.
    param([string]$Text)
    $sb = New-Object System.Text.StringBuilder
    foreach ($ch in $Text.Replace('\', '/').ToCharArray()) {
        if ($ch -eq '"') { [void]$sb.Append('\"') }
        elseif ([int]$ch -gt 126 -or [int]$ch -lt 32) { [void]$sb.AppendFormat('\U+{0:X4}', [int]$ch) }
        else { [void]$sb.Append($ch) }
    }
    return $sb.ToString()
}

function Get-TposLspFileName {
    # Same style as TPOSZWCAD2024_autoload.lsp: TPOS + product (no spaces) + year + _autoload.lsp
    param($Cad)
    $name = 'TPOS' + ($Cad.Product -replace '[^A-Za-z0-9]', '')
    if ($Cad.Year) { $name += [string]$Cad.Year }
    return $name + '_autoload.lsp'
}

function New-TposAutoloadLsp {
    # Writes <output folder>\TPOS<Product><Year>_autoload.lsp for the DLL that was just built.
    # The path baked in is the resolved location of that DLL; the LISP also looks next to itself and on the
    # CAD's support path, and it prints a message instead of failing when the DLL is not found.
    param([Parameter(Mandatory = $true)]$Cad, [Parameter(Mandatory = $true)][string]$DllPath)
    $dll = (Resolve-Path -LiteralPath $DllPath).Path
    $dir = Split-Path -Parent $dll
    $dllName = Split-Path -Leaf $dll
    $lspName = Get-TposLspFileName $Cad
    $lspPath = Join-Path $dir $lspName
    $baked = ConvertTo-TposLispString $dll
    $dllLisp = ConvertTo-TposLispString $dllName
    $lspLisp = ConvertTo-TposLispString $lspName
    $title = ConvertTo-TposLispString $Cad.Title
    $lines = @(
        (';;; TPOS add-in loader for ' + $title),
        (';;; Generated by the TPOS builder on ' + (Get-Date).ToString('yyyy-MM-dd HH:mm') + '. Do not edit; rebuild to regenerate.'),
        (';;; Load with APPLOAD (or add to the Startup Suite). It NETLOADs ' + $dllLisp + ' if that file exists.'),
        '(defun tpos:dir-of (path / i n)',
        '  (setq i 0 n (strlen path))',
        '  (while (and (> n 0) (not (member (substr path n 1) (list "/" "\\"))))',
        '    (setq n (1- n))',
        '  )',
        '  (if (> n 0) (substr path 1 (1- n)) nil)',
        ')',
        '(defun tpos:load-addin ( / self candidates dll)',
        ('  (setq candidates (list "' + $baked + '"))'),
        ('  (if (setq self (findfile "' + $lspLisp + '"))'),
        '    (if (tpos:dir-of self)',
        ('      (setq candidates (cons (strcat (tpos:dir-of self) "/' + $dllLisp + '") candidates))'),
        '    )',
        '  )',
        ('  (if (findfile "' + $dllLisp + '")'),
        ('    (setq candidates (append candidates (list (findfile "' + $dllLisp + '"))))'),
        '  )',
        '  (foreach c candidates',
        '    (if (and (null dll) c (findfile c)) (setq dll c))',
        '  )',
        '  (if dll',
        '    (progn (command "_.NETLOAD" dll) (princ (strcat "\nTPOS add-in loaded: " dll)))',
        ('    (princ "\nTPOS add-in not loaded: ' + $dllLisp + ' was not found next to this file or at the build location. Rebuild with TPOS-Builder or NETLOAD it manually.")'),
        '  )',
        '  (princ)',
        ')',
        '(tpos:load-addin)'
    )
    # UTF-8 without BOM (the content is pure ASCII), CRLF line endings.
    [IO.File]::WriteAllText($lspPath, (($lines -join "`r`n") + "`r`n"), (New-Object System.Text.UTF8Encoding($false)))
    return $lspPath
}

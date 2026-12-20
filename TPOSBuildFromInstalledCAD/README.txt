TPOS build-from-installed-CAD package
=====================================

What it does
------------
Build-TPOS.ps1 detects installed AutoCAD, ZWCAD (including ZWCAD MFG), progeCAD and GstarCAD,
shows each with its version, and builds the TPOS add-in for the one YOU choose. It compiles the
adapter for that CAD family against that installation's own managed API files and nothing else.
It never uses a placeholder DLL, never substitutes another CAD's DLL, and a detected product is
not treated as supported: a build is only attempted when its API files are present, and a DLL is
only reported after it compiled and passed a check that it references only that family's API.
This package ships NO prebuilt DLLs (the build\ folder is empty).

Run with the graphical dialog
-----------------------------
Double-click Build-TPOS.cmd. It opens the TPOS Builder window. Check one or more detected CADs, choose an
output folder with Browse, then click Build checked CAD(s). Build all builds every detected product that has
complete API files. The window shows build output and errors, and Open output folder opens the folder
containing the generated DLLs. A framework override is optional; leave it blank to use the target found
by the builder. If no safe target can be determined, the build is skipped with the reason shown.

Run from the command line
-------------------------
Build-TPOS.cmd -All
Build-TPOS.cmd -Target ZWCAD_MFG_2026
Build-TPOS.cmd -Target ZWCAD_MFG_2026 -Framework net47
Build-TPOS.cmd -Select 2
Other flags: -InstallPath <folder>, -SearchPath <folder>, -ListOnly, -NoMenu (= build all),
-InstallPaths <folder1> <folder2> ..., -RequireTargetingPack, -FrameworkReferenceDirectory,
-CompilerPath, -DotnetPath, -OutputRoot <folder>.
If no -OutputRoot is given, output goes to build\ inside this package. Products with incomplete API
files are listed and reported as SKIPPED.

The command-line mode ends with a BUILD SUCCEEDED / BUILD SUCCEEDED WITH WARNINGS / BUILD FAILED summary.
Build-TPOS.cmd pauses for a key press after command-line runs. The GUI remains open until you close it.
Full compiler output, warnings and errors are saved as build.log in the selected output folder
(or build\build.log inside this package when -OutputRoot is not supplied).
Exit code 0 = at least one DLL built and none failed.
Output: <output-folder>\<product-year>\TPOS_<product-year>.dll and BuildInfo.txt.
In the CAD: NETLOAD the DLL, then run TPOSUI.

Detection
---------
Registry (uninstall entries, Autodesk product keys, ZWSOFT/PSOFT/Gstarsoft keys) and the Autodesk,
ZWSOFT, PSOFT, Gstarsoft folders under Program Files on every fixed drive. Use -InstallPath or
-SearchPath for other locations. Executables: acad.exe, ZWCAD.exe, pcad.exe, gcad.exe.
ZWCAD MFG is recognised from "MFG" in the product/folder name; its folder layout could not be
checked in the environment this package was prepared in.

API files required (all must be in the install folder, otherwise the product is listed as INCOMPLETE
and the missing names are printed):
  AutoCAD   AcMgd.dll, AcDbMgd.dll (+ AcCoreMgd.dll when present)
  ZWCAD     ZwManaged.dll, ZwDatabaseMgd.dll
  progeCAD  IcCoreMgd_<v>.dll, IcMgd_<v>.dll, TD_Mgd_<v>.dll - all three from the SAME <v>
  GstarCAD  GcCoreMgd.dll, GcDbMgd.dll, GcMgd.dll
(AutoCAD LT has no managed API and cannot be built for.)

.NET target
-----------
Order used for each product (first hit wins):
  1. -Framework on the command line
  2. what the installation itself states: <host>.runtimeconfig.json / .deps.json, <host>.exe.config
     supportedRuntime sku, or the TargetFramework attribute in the host's own API assemblies (CONFIRMED)
  3. Config\Targets.json (key: slug, title, or "Title | FileVersion")   - pre-configured, NOT confirmed
  4. built-in defaults: ZWCAD 2024 net48, ZWCAD 2025/2026 net47, progeCAD 2026 net48; otherwise the
     lowest safe target for the API's CLR (net35 for CLR 2.0, net40 for CLR 4.0)   - NOT confirmed
Anything from 3 or 4 is labelled "NOT stated by the installation" in BuildInfo.txt. A value the API
assemblies prove impossible is rejected and that product is skipped with the reason. If the DLL fails
to load in your CAD, set the right value in Config\Targets.json and rebuild.

Runtime vs. SDK (what you must install to compile)
--------------------------------------------------
A .NET runtime only RUNS programs (the CAD itself needs one). Compiling needs more:
  .NET 5+ targets (net8.0-windows, net10.0-windows): the .NET SDK, same major version or newer.
      A runtime without the SDK cannot build; the script says so and lists SDKs and runtimes separately.
  .NET Framework targets (net35 ... net481): csc.exe (part of the installed .NET Framework 4.x) AND the
      reference assemblies for the target (the matching .NET Framework Developer/Targeting Pack).
      If only the runtime is present, the build continues against the installed 4.x runtime
      assemblies with a warning (recorded in BuildInfo.txt); -RequireTargetingPack makes it stop.
      net35 also needs the 3.5 System.Core reference assembly.

Source adapters (Source\<family>\)
----------------------------------
The same TPOS behaviour in each: modeless Table of Position dialog and TPOSUI, origin picked or typed in
the active UCS (X/Y from that origin), circle selection, diameter grouping and sequential tags, optional
center marks / datum symbol / arrows / remarks / title / column headers, cursor-following table preview
with the final table matching it, top-to-bottom and bottom-to-top order, merged centered title row.

Changes in this version (all four adapters):
 - The CENTER linetype loader no longer hard-codes "AutoCAD 2011" / "ZWCAD 2024" folders. It asks the
   running CAD to resolve its own .lin file, then searches the running CAD's install folder; if none
   loads, the layer falls back to Continuous instead of aborting the command.
 - Title row: every table now starts by unmerging row 0 and then merges the real title row explicitly
   (top row for top-to-bottom, last row for bottom-to-top), tolerating hosts that reject re-merging.
 - Sources are ASCII-only (the diameter sign is a \u00D8 escape) so a compiler code page cannot garble it.
 - progeCAD: Font qualified as System.Drawing.Font. GstarCAD: the per-cell text-rotation reset is called
   only if the installed API has SetTextRotation (looked up at run time), because that member could
   not be confirmed for Gssoft.Gscad.

Verification status - read this
-------------------------------
Honest status of what has and has not been proven:
 - Builder logic (detection, evidence, refusals, rsp generation, post-build checks) was run end to end
   for the .NET Framework path with all four adapters, using stand-in stub API assemblies and Roslyn.
   Stubs check only the builder and my edits' syntax/types (C# 3). They prove NOTHING about the real
   AutoCAD, ZWCAD, progeCAD or GstarCAD APIs.
 - NO adapter has been compiled against a real CAD installation by the package author, and none has been
   loaded in a CAD. That includes GstarCAD (Gssoft.Gscad) and progeCAD.
 - The progeCAD title-row code is the same as the AutoCAD code; it contains no progeCAD-specific merge
   handling. Whether IntelliCAD's Table.MergeCells behaves like AutoCAD's is untested.
 - The .NET 5+ project path was generated and its SDK/runtime checks tested, but could not complete a
   real build in the preparation environment (the Windows desktop targeting pack was not available).
 - The Windows Forms builder dialog was added in this package update. Its PowerShell syntax is checked,
   but the dialog has not been launched interactively in this environment.
 - If a compile fails, the compiler messages name the exact API members the installed assemblies lack.
   Send those messages; nothing is silently substituted.
 Earlier DLLs in build\ were removed: they were built by the previous scripts on another PC.

Self-test (no CAD or SDK needed): powershell -NoProfile -File Tests\Test-Builder.ps1

Pre-filled targets (Config\Targets.json)
---------------------------------------
"ZWCAD MFG 2026 | 26.8.0.19652" = net47. Source: the ZWCAD.NetApi 20.26.0 package ("ZWCAD 2026 COM and .Net API",
https://www.nuget.org/packages/ZWCAD.NetApi) targets .NET Framework 4.7. This is a published package for the
2026 release, not text from ZWSOFT's own SDK guide, so it is recorded here as the source. A net47 plugin loads on
newer 4.x runtimes (your PC has 4.8.1). Delete the entry to be asked again.

AutoLISP loader (.lsp) and the single-file TPOS-Builder.exe
-----------------------------------------------------------
Every successful build also writes an AutoLISP loader into the SAME folder as the DLL:
  <output>\<product-year>\TPOS_<product-year>.dll
  <output>\<product-year>\TPOS<Product><Year>_autoload.lsp     e.g. TPOSZWCAD2024_autoload.lsp,
                                                                 TPOSZWCADMFG2026_autoload.lsp,
                                                                 TPOSAutoCAD2024_autoload.lsp,
                                                                 TPOSGstarCAD2026_autoload.lsp,
                                                                 TPOSprogeCAD2026_autoload.lsp
It is made for every built AutoCAD, ZWCAD (incl. MFG), GstarCAD and progeCAD product. Load it with APPLOAD
(or add it to the Startup Suite); it NETLOADs the add-in and then you run TPOSUI.
 - The DLL is looked up next to the .lsp first (so you can move both files together), then at the resolved
   build path recorded when the DLL was built, then on the CAD support path. If none exists it prints
   "TPOS add-in not loaded: ... was not found" and does NOT call NETLOAD. No path is hard-coded in the source.
 - The file is plain ASCII/UTF-8 with NO byte-order mark, CRLF line endings; non-ASCII folder names are
   written as \U+XXXX escapes. The .lsp path is printed in the build summary, the final banner and BuildInfo.txt.
 - Not tested inside a real CAD, and TPOS-Builder.exe was not run on Windows (neither is available where this was prepared).

Rebuild the single-file TPOS-Builder.exe (run from this package folder; no input needed):
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Tools\Build-Exe.ps1
It zips this folder into payload.zip, compiles Tools\Launcher.cs with the Windows C# compiler (csc.exe of the
.NET Framework 4.x, no SDK needed) and embeds the payload. The new TPOS-Builder.exe is written NEXT TO this folder
(use -OutputExe <path> to choose). It prints the size and SHA256, and refuses to finish if the embedded payload
lacks the AutoLISP generator.

Verify the output after running TPOS-Builder.exe (or Build-TPOS.cmd):
  1. Output folder: TPOS-Output next to TPOS-Builder.exe (or the folder chosen with Browse / -OutputRoot).
  2. List it:   Get-ChildItem -Recurse .\TPOS-Output | Select-Object FullName, Length
     Expect per built CAD: TPOS_<product-year>.dll, TPOS<Product><Year>_autoload.lsp, BuildInfo.txt,
     and build.log in the output root. Every Length must be greater than 0.
  3. Self-test incl. the .lsp check:
     powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Tests\Test-Builder.ps1 -BuildOutput .\TPOS-Output

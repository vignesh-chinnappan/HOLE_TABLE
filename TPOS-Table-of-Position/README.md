# TPOS - Table of Position for AutoCAD, ZWCAD, progeCAD and GstarCAD

A CAD add-in that builds a *Table of Position* (hole table) from selected circles, plus a builder that
compiles the add-in for **the CAD you have installed**.

## What the add-in does
- Modeless Table of Position dialog, started with the `TPOSUI` command
- Origin picked or typed in the active UCS; X/Y are calculated from that origin
- Circle selection, grouping by diameter, sequential hole tags
- Optional centre marks, datum symbol, arrows, remarks, title and column-header rows
- Table preview follows the cursor; the final table is placed exactly as previewed
- Top-to-bottom or bottom-to-top table order, with a correctly merged and centred title row

## How the builder works
The builder (`Build-TPOS.cmd`, `Build-TPOS.ps1`) detects installed AutoCAD, ZWCAD (incl. ZWCAD MFG),
progeCAD and GstarCAD, shows the detected product and version, and compiles the matching source adapter in
`Source/` against **that installation's own managed API files**. Nothing is bundled:

- no CAD vendor DLLs, SDK files, samples or documentation are in this repository
- no prebuilt DLLs are in this repository
- no placeholder or substitute DLL is ever produced; a detected product is not assumed to be supported
- the .NET target is read from the installation when it states one, otherwise from `Config/Targets.json`
  or built-in defaults, and the build record says which

You need a **legitimately licensed CAD installation** to build, because the compiler needs that product's
own API assemblies. See `README.txt` for all options, the .NET runtime vs SDK explanation and troubleshooting.

```
Build-TPOS.cmd                              # window: pick one or more detected CADs
Build-TPOS.cmd -All                         # build every detected CAD with complete API files
Build-TPOS.cmd -Target ZWCAD_MFG_2026       # one product
```
Output goes to the chosen folder: `TPOS_<product>_<year>.dll`, `BuildInfo.txt` and a
`TPOS<Product><Year>_autoload.lsp` loader. In the CAD use `APPLOAD` (or `NETLOAD`) and run `TPOSUI`.

## Status - please read
- The four source adapters have been compiled **only against stand-in stub APIs**, never against the real
  AutoCAD, ZWCAD, progeCAD or GstarCAD assemblies, and have not been run inside those products by the
  maintainers of this repository. Treat every CAD as **unverified** until you build and test it yourself.
- Compiler errors against a real installation name the exact API members that differ; please open an issue
  with the build log.
- The .NET 5+ build path (SDK-style project) has not been completed end to end.

## Trademarks and notices
AutoCAD is a trademark of Autodesk, Inc.; ZWCAD of ZWSOFT; progeCAD of PSOFT; GstarCAD of Gstarsoft.
This project is independent and is not affiliated with, endorsed or supported by any of them. The add-in
uses each product's public .NET API through the assemblies you have installed. Use it only with software you
are licensed to use.

## Development
`Tests/Test-Builder.ps1` runs the offline self-test (no CAD needed). `Tools/Test-RepoClean.ps1` checks the
tree before publishing (no binaries, no personal paths, no licence-circumvention terms).

## License
No license file is included yet: add one before publishing (for example MIT or Apache-2.0).

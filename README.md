# TPOS - Table of Position (Hole Table) add-in for CAD

Adds a **Table of Position** (hole table) to your drawing from selected circles. Works with
AutoCAD, ZWCAD (including ZWCAD MFG), progeCAD and GstarCAD. A builder compiles the add-in for
the CAD installed on your PC.

> Created with AI assistance. Not yet verified against every real CAD version. Use at your own risk and
> test on a copy of your drawing first. No CAD vendor files are included.

## What you need
- Windows with **one licensed CAD installed** (AutoCAD, ZWCAD, progeCAD or GstarCAD)
- Windows PowerShell 5.1 (already part of Windows 10 and 11)
- .NET Framework 4.x (already on most PCs)

## How to build the add-in
1. Click **Code > Download ZIP**, then right-click the ZIP and choose **Extract All...**
2. Open the extracted folder and double-click **Build-TPOS.cmd**
3. In the window, tick your CAD (for example *ZWCAD MFG 2026*) and click **Build checked CAD(s)**
4. When it says `BUILD SUCCEEDED`, open the output folder. You will see:
   - `TPOS_<CAD>_<year>.dll` - the add-in
   - `TPOS<CAD><year>_autoload.lsp` - a loader file
   - `BuildInfo.txt` - what it was built against

If it says `BUILD FAILED`, open `build.log` in the output folder and open a GitHub issue with that file.

## How to load it in your CAD
1. In the CAD, type `APPLOAD`
2. Select the `..._autoload.lsp` file from the output folder and click **Load**
   (or type `NETLOAD` and pick the `.dll` directly)
3. Type **`TPOSUI`** to open the Table of Position dialog

To load it every time, add the `.lsp` file to the Startup Suite in the `APPLOAD` window.

## How to use the table
1. Run `TPOSUI`. The dialog stays open while you work.
2. Pick or type the **origin** (it is read in the active UCS).
3. Select the circles. They are grouped by diameter and tagged in order.
4. Choose the options you want: centre marks, datum symbol, arrows, remarks, title, column headers,
   and the table order (top-to-bottom or bottom-to-top).
5. Move the mouse to see the table preview, then click to place it where the preview shows.

## Command line options (optional)
```
Build-TPOS.cmd -All                      build every detected CAD
Build-TPOS.cmd -Target ZWCAD_MFG_2026    build one CAD
```

## Notes
- Nothing is downloaded. The builder uses the API files from the CAD you installed.
- The .NET version is chosen automatically. See `README.txt` for details.
- AutoCAD, ZWCAD, progeCAD and GstarCAD are trademarks of their owners. This project is independent.

## License
Add a license file (for example MIT) before reusing this code.

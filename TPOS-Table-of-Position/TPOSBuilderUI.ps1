#requires -Version 5.1
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$packageRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path (Join-Path $packageRoot 'Tools') 'TposBuild.Lib.ps1')

[System.Windows.Forms.Application]::EnableVisualStyles()

$form = New-Object System.Windows.Forms.Form
$form.Text = 'TPOS Add-in Builder'
$form.StartPosition = 'CenterScreen'
$form.ClientSize = New-Object System.Drawing.Size(1080, 740)
$form.MinimumSize = New-Object System.Drawing.Size(900, 640)
$form.Font = [System.Drawing.Font]::new('Segoe UI', 9)

$title = New-Object System.Windows.Forms.Label
$title.Text = 'Choose an installed CAD and build its TPOS add-in'
$title.Location = New-Object System.Drawing.Point(16, 12)
$title.Size = New-Object System.Drawing.Size(700, 24)
$title.Font = [System.Drawing.Font]::new('Segoe UI', 11, [System.Drawing.FontStyle]::Bold)
$form.Controls.Add($title)

$refreshButton = New-Object System.Windows.Forms.Button
$refreshButton.Text = 'Refresh CAD list'
$refreshButton.Location = New-Object System.Drawing.Point(920, 10)
$refreshButton.Size = New-Object System.Drawing.Size(142, 28)
$refreshButton.Anchor = 'Top,Right'
$form.Controls.Add($refreshButton)

$cadList = New-Object System.Windows.Forms.ListView
$cadList.Location = New-Object System.Drawing.Point(16, 44)
$cadList.Size = New-Object System.Drawing.Size(1046, 210)
$cadList.Anchor = 'Top,Left,Right'
$cadList.View = [System.Windows.Forms.View]::Details
$cadList.FullRowSelect = $true
$cadList.GridLines = $true
$cadList.MultiSelect = $true
$cadList.CheckBoxes = $true
$cadList.HideSelection = $false
[void]$cadList.Columns.Add('CAD / version', 190)
[void]$cadList.Columns.Add('Build readiness', 130)
[void]$cadList.Columns.Add('.NET target', 145)
[void]$cadList.Columns.Add('Installation folder', 550)
$form.Controls.Add($cadList)

$outputLabel = New-Object System.Windows.Forms.Label
$outputLabel.Text = 'Output folder for generated DLLs:'
$outputLabel.Location = New-Object System.Drawing.Point(16, 270)
$outputLabel.Size = New-Object System.Drawing.Size(260, 22)
$form.Controls.Add($outputLabel)

$outputBox = New-Object System.Windows.Forms.TextBox
$outputBox.Location = New-Object System.Drawing.Point(16, 294)
$outputBox.Size = New-Object System.Drawing.Size(930, 25)
$outputBox.Anchor = 'Top,Left,Right'
# The single-file launcher (TPOS-Builder.exe) sets TPOS_DEFAULT_OUTPUT to a folder next to the .exe.
$outputBox.Text = if ($env:TPOS_DEFAULT_OUTPUT) { $env:TPOS_DEFAULT_OUTPUT } else { Join-Path $packageRoot 'build' }
$form.Controls.Add($outputBox)

$browseButton = New-Object System.Windows.Forms.Button
$browseButton.Text = 'Browse...'
$browseButton.Location = New-Object System.Drawing.Point(954, 292)
$browseButton.Size = New-Object System.Drawing.Size(108, 28)
$browseButton.Anchor = 'Top,Right'
$form.Controls.Add($browseButton)

$frameworkLabel = New-Object System.Windows.Forms.Label
$frameworkLabel.Text = 'Framework override (optional):'
$frameworkLabel.Location = New-Object System.Drawing.Point(16, 333)
$frameworkLabel.Size = New-Object System.Drawing.Size(210, 22)
$form.Controls.Add($frameworkLabel)

$frameworkBox = New-Object System.Windows.Forms.TextBox
$frameworkBox.Location = New-Object System.Drawing.Point(224, 330)
$frameworkBox.Size = New-Object System.Drawing.Size(170, 25)
$frameworkBox.Anchor = 'Top,Left'
$form.Controls.Add($frameworkBox)

$frameworkHint = New-Object System.Windows.Forms.Label
$frameworkHint.Text = 'Leave blank to use the detected or configured target.'
$frameworkHint.Location = New-Object System.Drawing.Point(402, 333)
$frameworkHint.Size = New-Object System.Drawing.Size(400, 22)
$frameworkHint.Anchor = 'Top,Left'
$form.Controls.Add($frameworkHint)

$buildSelectedButton = New-Object System.Windows.Forms.Button
$buildSelectedButton.Text = 'Build checked CAD(s)'
$buildSelectedButton.Location = New-Object System.Drawing.Point(816, 328)
$buildSelectedButton.Size = New-Object System.Drawing.Size(145, 30)
$buildSelectedButton.Anchor = 'Top,Right'
$form.Controls.Add($buildSelectedButton)

$buildAllButton = New-Object System.Windows.Forms.Button
$buildAllButton.Text = 'Build all'
$buildAllButton.Location = New-Object System.Drawing.Point(970, 328)
$buildAllButton.Size = New-Object System.Drawing.Size(92, 30)
$buildAllButton.Anchor = 'Top,Right'
$form.Controls.Add($buildAllButton)

$logLabel = New-Object System.Windows.Forms.Label
$logLabel.Text = 'Build progress and messages:'
$logLabel.Location = New-Object System.Drawing.Point(16, 372)
$logLabel.Size = New-Object System.Drawing.Size(300, 22)
$form.Controls.Add($logLabel)

$logBox = New-Object System.Windows.Forms.TextBox
$logBox.Location = New-Object System.Drawing.Point(16, 396)
$logBox.Size = New-Object System.Drawing.Size(1046, 266)
$logBox.Anchor = 'Top,Bottom,Left,Right'
$logBox.Multiline = $true
$logBox.ReadOnly = $true
$logBox.ScrollBars = 'Both'
$logBox.WordWrap = $false
$logBox.Font = [System.Drawing.Font]::new('Consolas', 9)
$form.Controls.Add($logBox)

$progressBar = New-Object System.Windows.Forms.ProgressBar
$progressBar.Location = New-Object System.Drawing.Point(16, 674)
$progressBar.Size = New-Object System.Drawing.Size(780, 18)
$progressBar.Anchor = 'Bottom,Left,Right'
$progressBar.Style = [System.Windows.Forms.ProgressBarStyle]::Blocks
$form.Controls.Add($progressBar)

$statusLabel = New-Object System.Windows.Forms.Label
$statusLabel.Text = 'Ready.'
$statusLabel.Location = New-Object System.Drawing.Point(16, 700)
$statusLabel.Size = New-Object System.Drawing.Size(700, 22)
$statusLabel.Anchor = 'Bottom,Left'
$form.Controls.Add($statusLabel)

$openFolderButton = New-Object System.Windows.Forms.Button
$openFolderButton.Text = 'Open output folder'
$openFolderButton.Location = New-Object System.Drawing.Point(816, 674)
$openFolderButton.Size = New-Object System.Drawing.Size(145, 30)
$openFolderButton.Anchor = 'Bottom,Right'
$form.Controls.Add($openFolderButton)

$closeButton = New-Object System.Windows.Forms.Button
$closeButton.Text = 'Close'
$closeButton.Location = New-Object System.Drawing.Point(970, 674)
$closeButton.Size = New-Object System.Drawing.Size(92, 30)
$closeButton.Anchor = 'Bottom,Right'
$form.Controls.Add($closeButton)
$form.CancelButton = $closeButton

# The builder runs as a separate process. Its output is collected by compiled C# code (no PowerShell
# script block ever runs on a background thread, which is what caused "no Runspace available"), and a
# UI-thread timer copies the collected lines into the log box.
if (-not ('TposProcessRunner' -as [type])) {
    Add-Type -TypeDefinition @"
using System;
using System.Collections.Concurrent;
using System.Diagnostics;
public class TposProcessRunner
{
    private Process process;
    private readonly ConcurrentQueue<string> queue = new ConcurrentQueue<string>();
    public bool Running { get; private set; }
    public int ExitCode { get; private set; }
    public void Start(string fileName, string arguments, string workingDirectory)
    {
        ProcessStartInfo info = new ProcessStartInfo(fileName, arguments);
        info.WorkingDirectory = workingDirectory;
        info.UseShellExecute = false;
        info.CreateNoWindow = true;
        info.RedirectStandardOutput = true;
        info.RedirectStandardError = true;
        info.RedirectStandardInput = true;
        process = new Process();
        process.StartInfo = info;
        process.OutputDataReceived += delegate(object s, DataReceivedEventArgs e) { if (e.Data != null) queue.Enqueue(e.Data); };
        process.ErrorDataReceived += delegate(object s, DataReceivedEventArgs e) { if (e.Data != null) queue.Enqueue(e.Data); };
        ExitCode = -1;
        process.Start();
        Running = true;
        process.StandardInput.Close();
        process.BeginOutputReadLine();
        process.BeginErrorReadLine();
    }
    public bool TryDequeue(out string line) { return queue.TryDequeue(out line); }
    // True exactly once, when the process has ended and its output has been fully collected.
    public bool PollFinished()
    {
        if (!Running || !process.HasExited) return false;
        process.WaitForExit();
        ExitCode = process.ExitCode;
        Running = false;
        process.Dispose();
        return true;
    }
}
"@
}
$script:Runner = New-Object TposProcessRunner
$script:LogTimer = New-Object System.Windows.Forms.Timer
$script:LogTimer.Interval = 150

function Get-UiTargetText($cad) {
    $evidence = Get-TposTargetEvidence $cad
    if ($evidence.Status -eq 'Confirmed') { return ($evidence.Tfm + ' (detected)') }
    $saved = Get-TposSavedTarget $packageRoot $cad
    if ($saved) { return ($saved + ' (configured)') }
    $default = Get-TposDefaultTarget $cad $evidence
    if ($default) { return ($default.Tfm + ' (default; check record)') }
    return 'Not determined'
}

function Update-Buttons {
    $checkedCount = @($cadList.CheckedItems).Count
    $buildSelectedButton.Enabled = ($checkedCount -gt 0 -and -not $script:Runner.Running)
    $buildAllButton.Enabled = (($cadList.Items.Count -gt 0) -and -not $script:Runner.Running)
    $refreshButton.Enabled = -not $script:Runner.Running
    $browseButton.Enabled = -not $script:Runner.Running
    $outputBox.Enabled = -not $script:Runner.Running
    $frameworkBox.Enabled = -not $script:Runner.Running
}

function Refresh-CadList {
    $cadList.BeginUpdate()
    try {
        $cadList.Items.Clear()
        $installs = @(Get-TposInstalls)
        foreach ($cad in $installs) {
            $item = [System.Windows.Forms.ListViewItem]::new([string]$cad.Title)
            $readiness = if ($cad.Buildable) { 'Ready' } else { 'Missing API files' }
            [void]$item.SubItems.Add($readiness)
            [void]$item.SubItems.Add((Get-UiTargetText $cad))
            [void]$item.SubItems.Add($cad.Root)
            $item.Tag = $cad
            if (-not $cad.Buildable) { $item.ForeColor = [System.Drawing.Color]::DarkOrange }
            [void]$cadList.Items.Add($item)
        }
        if ($cadList.Items.Count -gt 0) {
            $cadList.Items[0].Selected = $true
            $statusLabel.Text = "Detected $($cadList.Items.Count) CAD installation(s). Select one and build."
        } else {
            $statusLabel.Text = 'No supported CAD installations were detected.'
        }
    } finally { $cadList.EndUpdate() }
    Update-Buttons
}

function Quote-ProcessArgument([string]$value) {
    $escaped = $value -replace '(\\*)"', '$1$1\"'
    $escaped = $escaped -replace '(\\+)$', '$1$1'
    return '"' + $escaped + '"'
}

function Start-Builder([bool]$all) {
    $outputRoot = $outputBox.Text.Trim()
    if (-not $outputRoot) {
        [System.Windows.Forms.MessageBox]::Show('Choose an output folder first.', 'TPOS Builder', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
        return
    }
    try { New-Item -ItemType Directory -Force -Path $outputRoot | Out-Null; $outputRoot = [IO.Path]::GetFullPath($outputRoot) }
    catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Output folder error', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null; return }

    $targetOverride = $frameworkBox.Text.Trim()
    if ($all -and $targetOverride) {
        [System.Windows.Forms.MessageBox]::Show('Clear the framework override before building all CADs. A single override may not match every CAD.', 'TPOS Builder', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
        return
    }
    $selectedCads = @()
    if (-not $all) {
        $selectedCads = @($cadList.CheckedItems | ForEach-Object { $_.Tag })
        if ($selectedCads.Count -eq 0) {
            [System.Windows.Forms.MessageBox]::Show('Check at least one CAD in the list first.', 'No CAD selected', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
            return
        }
        $notBuildable = @($selectedCads | Where-Object { -not $_.Buildable })
        if ($notBuildable.Count -gt 0) {
            $detail = foreach ($cad in $notBuildable) { "$($cad.Title): $($cad.Missing -join ', ')" }
            [System.Windows.Forms.MessageBox]::Show(('Uncheck CADs missing API files before building:`r`n' + ($detail -join "`r`n")), 'CAD API unavailable', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
            return
        }
        if ($targetOverride -and $selectedCads.Count -gt 1) {
            [System.Windows.Forms.MessageBox]::Show('A framework override can only be used with one checked CAD. Clear it or check only one CAD.', 'Framework override', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
            return
        }
    }

    $arguments = @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $packageRoot 'Build-TPOS.ps1'), '-OutputRoot', $outputRoot)
    if ($all) { $arguments += '-All' }
    else {
        $arguments += '-InstallPaths'
        $arguments += (($selectedCads | ForEach-Object { $_.Root }) -join '|')
    }
    if ($targetOverride) { $arguments += @('-Framework', $targetOverride) }
    $argumentLine = ($arguments | ForEach-Object { Quote-ProcessArgument ([string]$_) }) -join ' '

    $logBox.Clear()
    $logBox.AppendText("Starting build...`r`nOutput folder: $outputRoot`r`n`r`n")
    $statusLabel.Text = if ($all) { 'Building all detected CAD installations...' } else { "Building $($selectedCads.Count) checked CAD installation(s)..." }
    $progressBar.Style = [System.Windows.Forms.ProgressBarStyle]::Marquee
    Update-Buttons
    try {
        $script:Runner.Start((Join-Path $PSHOME 'powershell.exe'), $argumentLine, $packageRoot)
        $script:LogTimer.Start()
    } catch {
        $logBox.AppendText("`r`nCould not start the builder process: $($_.Exception.Message)`r`n")
        $statusLabel.Text = 'Build process failed.'
        $progressBar.Style = [System.Windows.Forms.ProgressBarStyle]::Blocks
    }
    Update-Buttons
}

$script:LogTimer.add_Tick({
    $line = $null
    $added = $false
    while ($script:Runner.TryDequeue([ref]$line)) {
        $logBox.AppendText([string]$line + [Environment]::NewLine)
        $added = $true
    }
    if ($added) { $logBox.SelectionStart = $logBox.TextLength; $logBox.ScrollToCaret() }
    if ($script:Runner.PollFinished()) {
        while ($script:Runner.TryDequeue([ref]$line)) { $logBox.AppendText([string]$line + [Environment]::NewLine) }
        $script:LogTimer.Stop()
        $progressBar.Style = [System.Windows.Forms.ProgressBarStyle]::Blocks
        $progressBar.Value = 0
        $code = $script:Runner.ExitCode
        if ($code -eq 0) { $statusLabel.Text = 'Build finished. See the status banner and DLL path in the log above.' }
        else { $statusLabel.Text = "Build did not succeed (exit code $code). See the errors in the log above." }
        $logBox.SelectionStart = $logBox.TextLength
        $logBox.ScrollToCaret()
        Update-Buttons
    }
})

$refreshButton.add_Click({
    try { Refresh-CadList }
    catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Detection error', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null }
})
$cadList.add_SelectedIndexChanged({ Update-Buttons })
$buildSelectedButton.add_Click({ Start-Builder $false })
$buildAllButton.add_Click({ Start-Builder $true })
$cadList.add_ItemChecked({ Update-Buttons })
$browseButton.add_Click({
    $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
    $dialog.Description = 'Choose where the generated TPOS DLLs and build log will be saved.'
    $dialog.ShowNewFolderButton = $true
    if (Test-Path -LiteralPath $outputBox.Text -PathType Container) { $dialog.SelectedPath = $outputBox.Text }
    if ($dialog.ShowDialog($form) -eq [System.Windows.Forms.DialogResult]::OK) { $outputBox.Text = $dialog.SelectedPath }
    $dialog.Dispose()
})
$openFolderButton.add_Click({
    try {
        $path = $outputBox.Text.Trim()
        if (-not (Test-Path -LiteralPath $path -PathType Container)) { New-Item -ItemType Directory -Force -Path $path | Out-Null }
        Start-Process -FilePath 'explorer.exe' -ArgumentList (Quote-ProcessArgument ([IO.Path]::GetFullPath($path)))
    } catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Open folder error', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null }
})
$closeButton.add_Click({ $form.Close() })
$form.add_FormClosing({ $script:LogTimer.Stop() })
$form.add_Shown({
    try { Refresh-CadList }
    catch { [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Detection error', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null }
})

[void][System.Windows.Forms.Application]::Run($form)

# Creates two desktop shortcuts that set the main display's resolution with set-display-mode.py:
# "Desktop 2560x1440" and "Desktop 5120x1440", both at 240 Hz, with the scaling left to the display
# (Windows Settings has the GPU scale 2560x1440 into a 5120x1440 signal instead). For the Samsung G9 on
# auto size: a real 2560x1440 signal makes it switch to its 27" picture size by itself.
# Run: powershell -ExecutionPolicy Bypass -File install-display-shortcuts.ps1  (no admin needed)
$ErrorActionPreference = 'Stop'
$script = Join-Path $PSScriptRoot 'set-display-mode.py'
$pyw = (Get-Command pythonw.exe -ErrorAction SilentlyContinue).Source
if (-not $pyw) {
    $py = (Get-Command python.exe -ErrorAction SilentlyContinue).Source
    if ($py) { $pyw = & $py -c "import sys,os;print(os.path.join(os.path.dirname(sys.executable),'pythonw.exe'))" }
}
if (-not $pyw -or -not (Test-Path $pyw)) { Write-Error 'pythonw.exe not found: install Python first (winget install Python.PythonInstallManager).' }
$desktop = [Environment]::GetFolderPath('Desktop')
$shell = New-Object -ComObject WScript.Shell
foreach ($m in @(@(2560, 1440), @(5120, 1440))) {
    $name = "Desktop $($m[0])x$($m[1]).lnk"
    $link = $shell.CreateShortcut((Join-Path $desktop $name))
    $link.TargetPath = $pyw
    $link.Arguments = "-I `"$script`" $($m[0]) $($m[1]) 240"
    $link.WorkingDirectory = $PSScriptRoot
    $link.IconLocation = 'C:\Windows\System32\imageres.dll,104'
    $link.Save()
    Write-Host "Created $name"
}

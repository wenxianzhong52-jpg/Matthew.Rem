# Matthew.Rem installer (run via the double-click bat). Per-user, no admin needed.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
$src  = $PSScriptRoot
$dest = Join-Path $env:USERPROFILE 'Matthew.Rem'
$ok = $false; $msg = ''
try {
    foreach ($f in 'Matthew.Rem.ps1', 'Matthew.Rem.vbs', 'uninstall.ps1') {
        if (-not (Test-Path -LiteralPath (Join-Path $src $f))) { throw ("Missing file: $f. Please extract ALL files from the zip first.") }
    }
    # stop a running copy (for upgrades)
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -like '*Matthew.Rem.ps1*' } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Start-Sleep -Milliseconds 500

    $upgrade = Test-Path -LiteralPath (Join-Path $dest 'Matthew.Rem.ps1')
    [void](New-Item -ItemType Directory -Path $dest -Force)
    foreach ($f in 'Matthew.Rem.ps1', 'Matthew.Rem.vbs', 'uninstall.ps1') {
        Copy-Item -LiteralPath (Join-Path $src $f) -Destination (Join-Path $dest $f) -Force
        Unblock-File -LiteralPath (Join-Path $dest $f) -ErrorAction SilentlyContinue
    }
    # Uninstall.bat (fall back to the non-English file name used by older packages)
    $bat = Join-Path $src 'Uninstall.bat'
    if (-not (Test-Path -LiteralPath $bat)) { $bat = Join-Path $src ([string]([char]0x5378 + [char]0x8F7D) + '.bat') }
    if (Test-Path -LiteralPath $bat) { Copy-Item -LiteralPath $bat -Destination (Join-Path $dest 'Uninstall.bat') -Force }

    [System.IO.File]::WriteAllText((Join-Path $dest 'version.txt'), '3.1', (New-Object System.Text.UTF8Encoding($false)))

    # seed todos.json (todos.json and state.json are never overwritten)
    $todo = Join-Path $dest 'todos.json'
    if (-not (Test-Path -LiteralPath $todo)) {
        $today = (Get-Date).ToString('yyyy-MM-dd')
        $items = @(
            [ordered]@{ id = 'demo0001'; text = 'Example: tick the box on the left to mark this done'; done = $false; due = $null },
            [ordered]@{ id = 'demo0002'; text = 'Example: add your own to-dos in the box below (you can delete this one)'; done = $false; due = $today },
            [ordered]@{ id = 'demo0003'; text = 'Example: right-click the floating ball to hide or quit'; done = $false; due = $null }
        )
        $json = ConvertTo-Json -InputObject ([ordered]@{ version = 1; items = $items }) -Depth 5
        [System.IO.File]::WriteAllText($todo, $json, (New-Object System.Text.UTF8Encoding($false)))
    }

    # Startup shortcut (per user)
    $startup = [Environment]::GetFolderPath('Startup')
    $lnkPath = Join-Path $startup 'Matthew.Rem.lnk'
    $ws = New-Object -ComObject WScript.Shell
    $lnk = $ws.CreateShortcut($lnkPath)
    $lnk.TargetPath = Join-Path $env:windir 'System32\wscript.exe'
    $lnk.Arguments = '"' + (Join-Path $dest 'Matthew.Rem.vbs') + '"'
    $lnk.WorkingDirectory = $dest
    $lnk.WindowStyle = 7
    $lnk.Description = 'Matthew.Rem floating reminder'
    $lnk.Save()

    # launch now
    Start-Process -FilePath (Join-Path $env:windir 'System32\wscript.exe') -ArgumentList ('"' + (Join-Path $dest 'Matthew.Rem.vbs') + '"')
    $running = $false
    for ($i = 0; $i -lt 12 -and -not $running; $i++) {
        Start-Sleep -Milliseconds 500
        $running = [bool](Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
            Where-Object { $_.CommandLine -like '*Matthew.Rem.ps1*' })
    }
    $errLog = Join-Path $dest 'error.log'
    if ($running) {
        $ok = $true
        if ($upgrade) { $head = 'Upgrade complete (your to-dos and ball position were kept)! ' } else { $head = 'Installation complete! ' }
        $msg = $head + 'A blue-purple "To-do" floating ball now appears on the right side of your screen (there is also a system tray icon).' + "`r`n`r`n" +
               'Click the ball to open your to-do list; right-click it to hide or quit. Matthew.Rem will start automatically when you sign in.' + "`r`n" +
               'To-do data file: ' + $todo
    } else {
        $msg = 'The files were copied, but Matthew.Rem does not appear to be running.' + "`r`n" + 'Please sign out and sign in again (or restart). If it still does not appear, check: ' + $errLog
    }
} catch {
    $msg = 'Installation failed: ' + $_.Exception.Message
}
if ($ok) { $icon = 'Information' } else { $icon = 'Error' }
[void][System.Windows.Forms.MessageBox]::Show($msg, 'Matthew.Rem', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::$icon)
if (-not $ok) { exit 1 }

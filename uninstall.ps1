# Matthew.Rem uninstaller
$ErrorActionPreference = 'Continue'
Add-Type -AssemblyName System.Windows.Forms
$dest = Join-Path $env:USERPROFILE 'Matthew.Rem'
$todo = Join-Path $dest 'todos.json'

Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -like '*Matthew.Rem.ps1*' } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

$lnk = Join-Path ([Environment]::GetFolderPath('Startup')) 'Matthew.Rem.lnk'
if (Test-Path -LiteralPath $lnk) { Remove-Item -LiteralPath $lnk -Force -ErrorAction SilentlyContinue }

$backup = ''
if (Test-Path -LiteralPath $todo) {
    $ans = [System.Windows.Forms.MessageBox]::Show('Back up your to-do data to your Documents folder?' + "`r`n`r`n" + 'Choose No to delete it along with the program.', 'Matthew.Rem Uninstall', [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
    if ($ans -eq 'Yes') {
        $backup = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'Matthew.Rem-todos-backup.json'
        Copy-Item -LiteralPath $todo -Destination $backup -Force
    }
}
# delete the folder after this script exits (it may be running from inside it)
Start-Process -FilePath 'cmd.exe' -WindowStyle Hidden -ArgumentList ('/c ping -n 3 127.0.0.1 >nul & rd /s /q "{0}"' -f $dest)
$m = 'Matthew.Rem has been uninstalled: the program was stopped, the startup shortcut removed, and the program folder deleted.'
if ($backup) { $m += "`r`nTo-do backup: " + $backup }
[void][System.Windows.Forms.MessageBox]::Show($m, 'Matthew.Rem', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information)

# Matthew.Rem — Floating To-Do Ball for Windows

A lightweight desktop to-do and reminder tool for Windows. An always-on-top, draggable floating ball opens your to-do panel with a single click, and when a to-do is due, a small reminder card slides in from the **bottom-left** corner of the screen without interrupting what you are doing.

🌐 **Website & download page:** https://wenxianzhong52-jpg.github.io/Matthew.Rem/

⬇️ **Direct download (latest version):** [Matthew.Rem.zip](https://github.com/wenxianzhong52-jpg/Matthew.Rem/releases/latest/download/Matthew.Rem.zip)

## Features

- 🎈 **Floating ball**: always on top and draggable; its position is remembered, and it shows the number of open to-dos.
- 📅 **Calendar panel**: click the ball to open your to-do list and a month calendar. Days with to-dos are marked with a dot; click a day to view or add to-dos for that day.
- ⏰ **Due times & early reminders**: give a to-do a specific time and optionally get reminded 5 / 15 / 30 / 60 minutes early.
- 🔔 **Bottom-left reminder card**: when a to-do is due, a small card slides in from the bottom-left corner without stealing focus from your current window. Choose **Done**, **Snooze**, or **Dismiss**.
- 🖱️ **Right-click menu & tray icon**: hide, show, or quit; when hidden, click the system tray icon to bring the ball back.
- 🚀 **Start with Windows**: appears automatically after you sign in.
- 🔒 **Local storage, offline**: to-dos are stored in `%USERPROFILE%\Matthew.Rem\todos.json`. No internet connection and no administrator rights required. Free.

## Installation

1. Download [Matthew.Rem.zip](https://github.com/wenxianzhong52-jpg/Matthew.Rem/releases/latest/download/Matthew.Rem.zip).
2. Right-click the zip file and choose **Extract All** (do not double-click files inside the zip).
3. Double-click **Install.bat**. After a few seconds the floating ball appears on your desktop.

## Uninstallation

Double-click **Uninstall.bat** (in the extracted folder, or `%USERPROFILE%\Matthew.Rem\Uninstall.bat`).

## Note: Windows shows "Unknown publisher"

The program is not digitally signed, so Windows SmartScreen may show "Windows protected your PC" / "Unknown publisher" the first time you run it. Click **More info** → **Run anyway**. All scripts are plain text and can be inspected with Notepad.

## System requirements

Windows 10 / 11 (uses the built-in PowerShell and WPF; no other software needs to be installed).

## Files

| File | Description |
| --- | --- |
| `Install.bat` | Install / upgrade (upgrades keep your to-do data) |
| `Uninstall.bat` | Uninstall |
| `install.ps1` / `uninstall.ps1` | Installer / uninstaller scripts |
| `Matthew.Rem.ps1` | Main program (floating ball, panel, calendar, reminders) |
| `Matthew.Rem.vbs` | Starts the main program without a console window |
| `User Guide.txt` | Detailed user guide |
| `docs/index.html` | Website & download page (GitHub Pages) |

See [User Guide.txt](<./User Guide.txt>) for more details.

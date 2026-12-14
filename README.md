<p align="center">
  <img src="assets/Day-And-Night-Look-Switcher.png" alt="Day and Night Look Switcher icon" width="128">
</p>

# Day and Night Look Switcher

Light by day, dark by night: switches the Windows look, wallpaper and theme at the times you choose.

![Version](https://img.shields.io/badge/version-v1.00-blue) ![Platform](https://img.shields.io/badge/platform-Windows-0078D6) ![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE) ![Licence](https://img.shields.io/badge/licence-MIT-green) ![Last commit](https://img.shields.io/github/last-commit/jason4bury/Day-And-Night-Look-Switcher)

## ✨ Features

Day and Night Look Switcher is a PowerShell/WPF tool that changes how Windows looks through the day: a day look and a night look, put on at the times you set or at sunrise and sunset.

- **Two looks**: for each one, light or dark apps, a light or dark taskbar and Start, a wallpaper, and a Windows theme file if you want one. Any part can be left as it is.
- **Set times or the sun**: switch at fixed times (such as 07:00 and 19:00), or at sunrise and sunset for your place, worked out on your PC with no internet. Move the switch earlier or later by some minutes.
- **Works with the app closed**: one tick makes a task in Windows Task Scheduler that switches at each change and when you sign in, and catches up after the PC was asleep or off. No admin rights needed, and no console window flashes up.
- **By hand too**: Day look now and Night look now keep a look on until the next switch; Back to the timetable puts on the one that's due.
- **What's happening**: what's on now, when the next switch is, today's sunrise and sunset, and a log of recent switches.
- **Light, dark or the same as Windows** for the app itself, slim scroll bars, Help (F1) and About.

## 🖼️ Screenshots

![Day and Night Look Switcher main window](docs/screenshots/main-window.png)

## 📋 Requirements

- Windows 10 (1809 or later) or Windows 11.
- Windows PowerShell 5.1 (built into Windows) with .NET Framework 4.7.2 or later.

## 📦 Installation

1. Download `Day-And-Night-Look-Switcher-v1.00.zip` from the [latest release](../../releases/latest) and unzip it wherever you like to keep it.
2. Double-click **Day and Night Look Switcher.cmd** in the unzipped folder. It makes a **Day and Night Look Switcher** shortcut there and in the Start menu, and starts the tool. From then on, use the shortcut, the Start menu or a pinned taskbar button.

Nothing is installed. Windows settings change only when a look is put on, and the scheduled task is only made when you tick **Switch automatically** (untick it to take the task away). The shortcut runs the script with PowerShell's execution policy bypassed for that run only.

**From the repo:** clone it and double-click **Start Day and Night Look Switcher.cmd**.

### Why no exe

Home tools used to ship as PS2EXE exes, and antivirus programs (ESET among them) kept flagging those exes as generic trojans by mistake. A plain script and a shortcut give the same one-click start without the false alarms, and you can read exactly what runs.

### Build a release

Double-click **Build.cmd** in the repo folder. It reads `build.json`, checks every script for syntax errors and that `$script:AppVersion` matches the newest `CHANGELOG.md` entry, runs PSScriptAnalyzer if it's installed, copies the release files into `..\Builds\Day and Night Look Switcher v<version>\`, zips that folder for the GitHub release, refreshes `..\Builds\Day and Night Look Switcher.lnk` (what the Home Launcher starts) and scans the result with ESET's command-line scanner if it's installed.

`tools\Make-Icon.ps1 -Colour '#RRGGBB'` redraws the icon in the app's colour.

## 🚀 Usage

1. Start Day and Night Look Switcher (the shortcut, the Start menu, or **Day and Night Look Switcher.cmd**).
2. Set up the **Day look** and the **Night look**: light or dark for apps and for Windows, and **Choose picture...** for a wallpaper if you want one. **Put it on now** tries a look straight away.
3. Under **When**, pick **Set times** and type the times, or **Sunrise and sunset** and pick your nearest place (or **Somewhere else** and type its latitude and longitude).
4. Tick **Switch automatically, even when this app is closed**. That's it: you can close the app.
5. Want the other look for a while? **Day look now** or **Night look now** keeps it on until the next switch.

After updating to a new version, open the new version once: it points the switching task at itself.

## ⚙️ Configuration

**Where settings live:** everything Day and Night Look Switcher stores is in `%APPDATA%\Day and Night Look Switcher\`. It stays on your PC and is never inside the repo or the `Builds\` folder, so rebuilding or updating can't touch it. Nothing is sent anywhere.

- `settings.json`: the two looks, when they come on, and where the window was.
- `switches.log`: when each look came on.
- `Day and Night Look Switcher.log`: what the scheduled task did, and anything that went wrong.

The scheduled task is called **Day and Night Look Switcher**, in the top folder of Task Scheduler.

**Settings** has this app's own look (Light, Dark or the same as Windows).

## 📝 Changelog

See [CHANGELOG.md](CHANGELOG.md).

## 📄 Licence

[MIT](LICENSE). Copyright (c) 2026 Jason Rhodes.

Created by Jason Rhodes, built with Claude (Anthropic).

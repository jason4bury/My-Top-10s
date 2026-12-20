<p align="center">
  <img src="assets/My-Top-10s.png" alt="My Top 10s icon" width="128">
</p>

# My Top 10s

Keep your top ten song lists, play them, count them down and turn them into playlists.

![Version](https://img.shields.io/badge/version-v1.00-blue) ![Platform](https://img.shields.io/badge/platform-Windows-0078D6) ![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE) ![Licence](https://img.shields.io/badge/licence-MIT-green) ![Last commit](https://img.shields.io/github/last-commit/jason4bury/My-Top-10s)

## ✨ Features

My Top 10s is a PowerShell/WPF app for Windows. Make lists of your ten favourite songs for anything you like (TV themes, the 80s, chill-out ...), link each song to its music file, and play the list, count it down from 10 to 1, turn it into a playlist, print it or save it as a picture to share. Everything stays on your PC; it doesn't use the internet.

- **Your lists, grouped by category**: categories you make up yourself, with a search box (and Clear button) that finds a list by its name, its category or any song in it. **Categories...** adds, renames and removes them.
- **Numbered 1 to 10**: each song has a title, an artist, its music file and a note if you want one. Songs with no file, or whose file has gone, are clearly marked, and the status bar counts the songs not found in all your lists.
- **Drag to reorder**, or use **Move up** / **Move down** (Ctrl+Up / Ctrl+Down).
- **Play**: the play button beside a song plays just that song; **Play** plays the list from number 1; **Countdown 10 to 1** plays it like a chart show, with the number showing in the player. Previous, play/pause, stop and next (after a single song they play the song above or below it), a position bar and a volume slider (remembered, with a speaker button to turn the sound off).
- **Find my songs**: pick your music folder once. It's read in the background (titles and artists from MP3 and FLAC tags, or from file and folder names) and remembered, so **Find file...** finds a song as you type. Missing songs are linked by themselves when your music has the same title by the same artist.
- **Make playlist**: saves the list as an .m3u8 (or .m3u) playlist, number 1 first or as a countdown, wherever you choose.
- **Save as picture**: the list as an emerald PNG picture, ready to send to friends.
- **Print** the list on any printer.
- **Import lists...** from text files, Word .docx documents, .csv spreadsheets and .m3u/.m3u8 playlists ("Artist - Title", "1. Artist - Title", "Title by Artist" ...). One file can hold many lists; you see what was found before anything is added.
- **Light, dark or the same as Windows**, slim scroll bars, Help (F1) and About. It remembers the window's size and place and the list you had open.

## 🖼️ Screenshots

![My Top 10s with a TV themes list](docs/screenshots/main-window.png)

![The dark look](docs/screenshots/main-window-dark.png)

<img src="docs/screenshots/list-picture.png" alt="A list saved as a picture" width="420">

*The songs, artists and lists in the screenshots are made up.*

## 📋 Requirements

- Windows 10 or 11.
- Windows PowerShell 5.1 (built into Windows) with .NET Framework 4.7.2 or later.
- Songs are played by Windows itself: MP3, M4A, WMA, WAV, AAC, and FLAC on Windows 10 or later.

## 📦 Installation

1. Download `My-Top-10s-v1.00.zip` from the [latest release](../../releases/latest) and unzip it wherever you like to keep it.
2. Double-click **My Top 10s.cmd** in the unzipped folder. It makes a **My Top 10s** shortcut there and in the Start menu, and starts the tool. From then on, use the shortcut, the Start menu or a pinned taskbar button.

Nothing is installed and no Windows settings are changed. The shortcut runs the script with PowerShell's execution policy bypassed for that run only.

**From the repo:** clone it and double-click **Start My Top 10s.cmd**.

### Why no exe

Home tools used to ship as PS2EXE exes, and antivirus programs (ESET among them) kept flagging those exes as generic trojans by mistake. A plain script and a shortcut give the same one-click start without the false alarms, and you can read exactly what runs.

### Build a release

Double-click **Build.cmd** in the repo folder. It reads `build.json`, checks every script for syntax errors and that `$script:AppVersion` matches the newest `CHANGELOG.md` entry, runs PSScriptAnalyzer if it's installed, copies the release files into `..\Builds\My Top 10s v<version>\`, zips that folder for the GitHub release, refreshes `..\Builds\My Top 10s.lnk` (what the Home Launcher starts) and scans the result with ESET's command-line scanner if it's installed.

`tools\Make-Icon.ps1` draws the icon in the app's colour, `tools\New-TestData.ps1` makes made-up test music and lists, and `tools\Test-Start.ps1` is the start test (see the notes at its top); none of them is part of the release.

## 🚀 Usage

1. Start My Top 10s (the shortcut, the Start menu, or **My Top 10s.cmd**).
2. Open **Settings** and pick your music folder (so it can find your songs), then **Save**.
3. Click **New list**, give it a name and a category.
4. Click **Add song**: type the title and artist, then **Find in my music...** (or **Browse...**) for its file, and add a note if you like. Do the same up to number 10.
5. Drag songs into the order you want, then click **Play** or **Countdown 10 to 1**.
6. **Make playlist**, **Save as picture** or **Print** to share it. Already have lists in a file? Use **Import lists...**.

## ⚙️ Configuration

Everything is set in **Settings**: your music folder (Browse picks it; Open shows it; Clear empties the box), how much of your music has been read (with **Read my music again**), whether missing songs are linked by themselves, and the look (Light, Dark or the same as Windows). Settings stays open after Save.

It starts blank: no lists and no music folder until you make or pick them.

**Where settings live:** your lists and settings are in `%APPDATA%\My Top 10s\` (`lists.json` and `settings.json`; the copy before each save is kept as `lists.previous.json`). The music index is a cache in `%LOCALAPPDATA%\My Top 10s\`, made again if you delete it. They stay on your PC and are never inside the repo or the `Builds\` folder, so rebuilding or updating can't touch them.

## 📝 Changelog

See [CHANGELOG.md](CHANGELOG.md).

## 📄 Licence

[MIT](LICENSE). Copyright (c) 2026 Jason Rhodes.

Created by Jason Rhodes, built with Claude (Anthropic).

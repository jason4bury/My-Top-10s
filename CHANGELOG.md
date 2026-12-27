# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), with versions numbered
`<major>.<minor>` and a two-digit minor (v1.00, v1.01 ... v1.10) to match the release folder names.

## [Unreleased]

## [1.03] - 2026-12-27

### Changed
- **Help** has a new look, like Download Queue Board's: buttons along the top for each topic (Getting started, Songs, Playing, Sharing and More), a big title for the page, headings in the app's colour, and lists with bullets and numbers so the steps are easier to follow. The wording is the same, just grouped into pages.

## [1.02] - 2026-12-26

### Changed
- Behind the scenes only: notes in the code now explain each place where the app ignores a problem on purpose (for example when it can't read the Windows light or dark setting, it simply uses the light look). Nothing works differently.
- Easier-to-see scrollbars in the light look: the scrollbar handle is darker, so it stands out from the page. The dark look is unchanged.

## [1.01] - 2026-12-25

### Changed
- **Help** now names every button: Browse for a file..., and the right-click Find file in my music... and Remove from this list...

## [1.00] - 2026-12-19
First release.

### Added
- Top ten song lists grouped by categories you make up, with a search box (lists, categories and songs) and a Clear button, Categories... to add, rename and remove them, and Rename / category and Delete list (asks first).
- Songs numbered 1 to 10 with title, artist, music file and an optional note; No file linked and File not found marked on each song, and the number of songs not found in all lists in the status bar.
- Drag to reorder, Move up / Move down (Ctrl+Up / Ctrl+Down), Edit (double-click), Find file, Remove (asks first; files are never touched).
- Play a song, Play the list from number 1, or Countdown from 10 to 1, with Windows' own player: previous, play/pause, stop, next (they follow the countdown order, play the song above or below after a single song, and Next starts the list when nothing is playing), position bar, a volume slider (remembered between starts, with a speaker button to turn the sound off and on) and a now-playing line with the song's number.
- Find my songs: the music folder chosen in Settings is read in the background into a cached index (titles and artists from MP3 ID3 and FLAC tags, else file and folder names); search as you type; missing songs linked by themselves when the title and artist match (can be turned off); Read my music again.
- Make playlist (.m3u8 or .m3u, number 1 first or countdown), Save as picture (emerald PNG), Print.
- Import lists... from .txt, Word .docx, .csv (with Title/Artist/Note/List/Category/No headings, or plain artist,title) and .m3u/.m3u8, with a preview, Artist - Title or Title - Artist, a category and linking to your music.
- Emerald colour (#0E8A4F), Light / Dark / Follow Windows look, slim scroll bars, a solid multi-size taskbar icon (a "10" over a winners' podium), "My Top 10s v1.00" in the title bar, the app's own message boxes, Help (F1), About, Settings that stay open after Save, Windows 11 folder picker, and a window that remembers its size and place.
- Lists and settings in %APPDATA%\My Top 10s (lists.previous.json kept before each save); the music index in %LOCALAPPDATA%\My Top 10s. Starts blank.

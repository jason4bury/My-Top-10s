<#
.SYNOPSIS
    My Top 10s - Keep your top ten song lists, play them, count them down and turn them into playlists.

.DESCRIPTION
    PowerShell/WPF tool for keeping top ten song lists linked to your music files.

    Lists are grouped by category (TV Themes, 80s, Chill-Out ... you make them up). Each list holds
    up to ten songs, numbered 1 to 10, each with a title, an artist, an optional note and a link to
    an audio file. Play a list from number 1, count it down from 10 to 1, make an .m3u8 or .m3u
    playlist, print it, or save it as a picture. Find my songs reads your music folder once (kept
    in a cache) so you can find and link songs by typing, and links missing songs by itself.
    Old lists can be imported from .txt, .csv, .m3u/.m3u8 and Word .docx files.

    Project layout (house style):
        <project>\Source\               the git repo (this script is in Source\src\)
        <project>\Source\assets\        icon (.ico) and logo (.png)
        <project>\Builds\               "My Top 10s v<version>\" release folders, their zips and
                                        "My Top 10s.lnk", made by Build.cmd (no exe)
    Settings and lists: %APPDATA%\My Top 10s. The music index (a cache): %LOCALAPPDATA%\My Top 10s.

.NOTES
    Author:    Jason Rhodes
    Copyright: (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
    Version:   see $script:AppVersion below and CHANGELOG.md
    Runs in Windows PowerShell 5.1 on an STA thread (WPF needs it).
#>

#Requires -Version 5.1

$ErrorActionPreference = 'Stop'

# The version lives here and in CHANGELOG.md; Build.cmd stops if they disagree.
# Two-digit minor: 1.00, 1.01 ... 1.10. The release folder is "My Top 10s v<version>".
$script:AppName     = 'My Top 10s'
$script:AppVersion  = '1.03'
$script:Description = 'PowerShell/WPF tool for keeping top ten song lists linked to your music files'
$script:Copyright   = 'Copyright (c) 2026 Jason Rhodes'
$script:RepoUrl     = 'https://github.com/jason4bury/My-Top-10s'
$script:IsPrivate   = $false   # private tools keep their data in <project>\Data
$script:AppId       = 'jason4bury.My-Top-10s'   # taskbar ID; the shortcut made by New-MyTop10sShortcut.ps1 uses the same one

# The app's one colour, fixed at build time (no colour setting in the app). Change it here only;
# the light and dark shades are worked out from it. tools\Make-Icon.ps1 reads it to draw the icon.
$script:AccentColour = '#0E8A4F'   # Emerald (chosen at build time; no colour setting in the app)
$script:FillColour   = '#0C7D47'   # a touch deeper, behind white text: 5.2:1, easy to read

# A list holds ten songs at most.
$script:MaxSongs = 10

# ---------------------------------------------------------------------------
#  Where is everything? No exe: this script runs from Source\src\ (while
#  developing) or from a release folder, Builds\My Top 10s v<version>\ (or
#  wherever the release zip was unpacked), with assets\ beside it.
# ---------------------------------------------------------------------------
# WPF needs an STA thread. Started any other way, restart in Windows PowerShell with -STA.
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"")
    return
}

# One taskbar button with the tool's own icon (not PowerShell's), and pinning it pins the tool.
try {
    Add-Type -Namespace 'HomeTool' -Name 'Shell' -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);'
    [void][HomeTool.Shell]::SetCurrentProcessExplicitAppUserModelID($script:AppId)
} catch { Write-Verbose "No taskbar ID: $($_.Exception.Message)" }

$script:ProgramDir = Split-Path -Parent $PSCommandPath
$script:AssetsDir  = @((Join-Path $script:ProgramDir 'assets'), (Join-Path (Split-Path -Parent $script:ProgramDir) 'assets')) |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $script:AssetsDir) { $script:AssetsDir = Join-Path $script:ProgramDir 'assets' }

function Get-DataDir {
    <# Public tools: %APPDATA%\<App Name>. Never inside Source\ (keeps personal data out of git) or a
       release folder (each version has its own). MT_DATA_DIR overrides it (for tests). #>
    if ($env:MT_DATA_DIR) { return $env:MT_DATA_DIR }
    if (-not $script:IsPrivate) { return (Join-Path $env:APPDATA $script:AppName) }
    $up = Split-Path -Parent $script:ProgramDir
    if (@('Source', 'Builds') -contains (Split-Path -Leaf $up)) { return (Join-Path (Split-Path -Parent $up) 'Data') }
    return (Join-Path $script:ProgramDir 'Data')
}
$script:DataDir      = Get-DataDir
$script:LocalDir     = if ($env:MT_DATA_DIR) { Join-Path $env:MT_DATA_DIR 'Local' } else { Join-Path $env:LOCALAPPDATA $script:AppName }
$script:SettingsPath = Join-Path $script:DataDir 'settings.json'
$script:ListsPath    = Join-Path $script:DataDir 'lists.json'
$script:LogPath      = Join-Path $script:DataDir "$($script:AppName).log"
$script:IndexPath    = Join-Path $script:LocalDir 'music-index.txt'
foreach ($d in $script:DataDir, $script:LocalDir) {
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml, System.IO.Compression, System.IO.Compression.FileSystem, ReachFramework, System.Printing

# Folder picker: when this tool needs the user to choose a folder, use
#   $dlg = New-Object HomeTools.FolderDialog; $dlg.Description = '...'; if ($dlg.ShowDialog() -eq 'OK') { $dlg.SelectedPath }
# (Windows' own Explorer-style box), never System.Windows.Forms.FolderBrowserDialog.
# ---------------------------------------------------------------------------
#  Home Tools folder picker (shared helper, v1.00)
#
#  Windows' own Explorer-style "Select Folder" box (IFileOpenDialog with
#  FOS_PICKFOLDERS) in place of the old "Browse For Folder" tree.
#
#  HomeTools.FolderDialog has the same members as
#  System.Windows.Forms.FolderBrowserDialog, so a tool swaps
#      New-Object System.Windows.Forms.FolderBrowserDialog
#  for
#      New-Object HomeTools.FolderDialog
#  and keeps the rest of its code (Description, SelectedPath, ShowDialog,
#  Dispose, the "-eq 'OK'" checks).
#
#  - Description becomes the box's title; SelectedPath is where it opens
#    (or the nearest folder above it that still exists).
#  - ShowDialog() / ShowDialog($owner): $owner can be a WinForms form, a WPF
#    window, a window handle or nothing (then the active window owns it).
#  - Returns [System.Windows.Forms.DialogResult] OK / Cancel when WinForms is
#    loaded, or the text 'OK' / 'Cancel' when it isn't (compares the same).
#  - No generic collections, so it compiles in Windows PowerShell 5.1 and
#    PowerShell 7 alike.
#
#  Canonical copy: E:\Created\_shared\Folder-Picker\Folder-Picker.ps1.
#  Tools are single-file builds, so each tool carries its own copy of this block.
# ---------------------------------------------------------------------------
if (-not ('HomeTools.FolderDialog' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
namespace HomeTools {
    [ComImport, Guid("DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7")] internal class FileOpenDialogCom { }
    [ComImport, Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IShellItem {
        void BindToHandler(IntPtr pbc, ref Guid bhid, ref Guid riid, out IntPtr ppv);
        void GetParent(out IShellItem ppsi);
        void GetDisplayName(uint sigdnName, [MarshalAs(UnmanagedType.LPWStr)] out string ppszName);
        void GetAttributes(uint sfgaoMask, out uint psfgaoAttribs);
        void Compare(IShellItem psi, uint hint, out int piOrder);
    }
    [ComImport, Guid("42f85136-db7e-439c-85f1-e4075d135fc8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IFileOpenDialog {
        [PreserveSig] int Show(IntPtr parent);
        void SetFileTypes(uint cFileTypes, IntPtr rgFilterSpec);
        void SetFileTypeIndex(uint iFileType);
        void GetFileTypeIndex(out uint piFileType);
        void Advise(IntPtr pfde, out uint pdwCookie);
        void Unadvise(uint dwCookie);
        void SetOptions(uint fos);
        void GetOptions(out uint pfos);
        void SetDefaultFolder(IShellItem psi);
        void SetFolder(IShellItem psi);
        void GetFolder(out IShellItem ppsi);
        void GetCurrentSelection(out IShellItem ppsi);
        void SetFileName([MarshalAs(UnmanagedType.LPWStr)] string pszName);
        void GetFileName([MarshalAs(UnmanagedType.LPWStr)] out string pszName);
        void SetTitle([MarshalAs(UnmanagedType.LPWStr)] string pszTitle);
        void SetOkButtonLabel([MarshalAs(UnmanagedType.LPWStr)] string pszText);
        void SetFileNameLabel([MarshalAs(UnmanagedType.LPWStr)] string pszLabel);
        void GetResult(out IShellItem ppsi);
    }
    public class FolderDialog : IDisposable {
        [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
        private static extern void SHCreateItemFromParsingName(string pszPath, IntPtr pbc, ref Guid riid, out IShellItem ppv);
        [DllImport("user32.dll")] private static extern IntPtr GetActiveWindow();

        public string Description = "";
        public string SelectedPath = "";
        public string InitialDirectory = "";
        public string OkButtonLabel = "";
        public bool ShowNewFolderButton = true;      // kept for FolderBrowserDialog code; the new box always has New folder
        public bool UseDescriptionForTitle = true;
        public bool AutoUpgradeEnabled = true;      // kept for FolderBrowserDialog code; always the new box
        public object RootFolder;                    // kept for FolderBrowserDialog code; not used
        public object Tag;

        public object ShowDialog() { return ShowDialog(null); }

        public object ShowDialog(object owner) {
            IFileOpenDialog dlg = (IFileOpenDialog)new FileOpenDialogCom();
            try {
                uint options;
                dlg.GetOptions(out options);
                dlg.SetOptions(options | 0x20 | 0x40 | 0x800);   // pick folders, file system only, must exist
                if (!string.IsNullOrEmpty(Description)) { dlg.SetTitle(Description.Replace("\r", " ").Replace("\n", " ")); }
                if (!string.IsNullOrEmpty(OkButtonLabel)) { dlg.SetOkButtonLabel(OkButtonLabel); }
                string start = NearestFolder(string.IsNullOrEmpty(SelectedPath) ? InitialDirectory : SelectedPath);
                if (start != null) {
                    try { Guid g = typeof(IShellItem).GUID; IShellItem item; SHCreateItemFromParsingName(start, IntPtr.Zero, ref g, out item); dlg.SetFolder(item); }
                    catch (Exception) { }
                }
                if (dlg.Show(OwnerHandle(owner)) != 0) { return Result("Cancel"); }
                IShellItem result;
                dlg.GetResult(out result);
                string path;
                result.GetDisplayName(0x80058000, out path);   // SIGDN_FILESYSPATH
                SelectedPath = path;
                return Result("OK");
            } finally { Marshal.ReleaseComObject(dlg); }
        }

        public void Reset() { Description = ""; SelectedPath = ""; InitialDirectory = ""; OkButtonLabel = ""; }
        public void Dispose() { }

        private static string NearestFolder(string path) {
            try {
                string p = string.IsNullOrEmpty(path) ? null : path.Trim().Trim('"');
                while (!string.IsNullOrEmpty(p)) {
                    if (Directory.Exists(p)) { return p; }
                    p = Path.GetDirectoryName(p);
                }
            } catch (Exception) { }
            return null;
        }

        private static IntPtr OwnerHandle(object owner) {
            try {
                if (owner is IntPtr) { return (IntPtr)owner; }
                if (owner != null) {
                    PropertyInfo h = owner.GetType().GetProperty("Handle");
                    if (h != null && h.PropertyType == typeof(IntPtr)) { return (IntPtr)h.GetValue(owner, null); }
                    Type helper = FindType("System.Windows.Interop.WindowInteropHelper");   // WPF window
                    if (helper != null) {
                        object w = Activator.CreateInstance(helper, new object[] { owner });
                        return (IntPtr)helper.GetProperty("Handle").GetValue(w, null);
                    }
                }
            } catch (Exception) { }
            return GetActiveWindow();
        }

        private static object Result(string name) {
            Type t = FindType("System.Windows.Forms.DialogResult");
            if (t != null) { return Enum.Parse(t, name); }
            return name;
        }

        private static Type FindType(string fullName) {
            foreach (Assembly a in AppDomain.CurrentDomain.GetAssemblies()) {
                Type t = a.GetType(fullName, false);
                if (t != null) { return t; }
            }
            return null;
        }
    }
}
'@
}

# ---------------------------------------------------------------------------
#  The songs, the lists and the music index (C#, so reading a big music
#  folder runs in the background and the window stays responsive).
# ---------------------------------------------------------------------------
if (-not ('MyTop10s.Song' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Globalization;
using System.IO;
using System.Text;
using System.Threading.Tasks;

namespace MyTop10s {
    public class Bindable : INotifyPropertyChanged {
        public event PropertyChangedEventHandler PropertyChanged;
        protected void Changed(string name) { PropertyChangedEventHandler h = PropertyChanged; if (h != null) h(this, new PropertyChangedEventArgs(name)); }
    }

    public class Song : Bindable {
        string title = "", artist = "", path = "", note = "", state = "nofile"; int number; bool playing;
        public string Title { get { return title; } set { title = (value ?? "").Trim(); Changed("Title"); } }
        public string Artist { get { return artist; } set { artist = (value ?? "").Trim(); Changed("Artist"); Changed("ArtistLine"); } }
        public string ArtistLine { get { return artist.Length > 0 ? artist : "(no artist)"; } }
        public string Path { get { return path; } set { path = (value ?? "").Trim(); Changed("Path"); Changed("PathTip"); } }
        public string PathTip { get { return path.Length > 0 ? path : "No file linked yet: use Edit or Find file"; } }
        public string Note { get { return note; } set { note = (value ?? "").Trim(); Changed("Note"); Changed("NoteVisibility"); } }
        public string NoteVisibility { get { return note.Length > 0 ? "Visible" : "Collapsed"; } }
        public int Number { get { return number; } set { number = value; Changed("Number"); } }
        public string State { get { return state; } set { state = value; Changed("State"); Changed("StateText"); Changed("StateVisibility"); Changed("CanPlay"); Changed("PlayTip"); } }
        public string StateText { get { return state == "missing" ? "File not found" : (state == "nofile" ? "No file linked" : ""); } }
        public string StateVisibility { get { return state == "ok" ? "Collapsed" : "Visible"; } }
        public bool CanPlay { get { return state == "ok"; } }
        public bool Playing { get { return playing; } set { playing = value; Changed("Playing"); Changed("PlayGlyph"); Changed("PlayTip"); } }
        public string PlayGlyph { get { return playing ? "\uE71A" : "\uE768"; } }
        public string PlayTip { get { return playing ? "Stop" : (state == "ok" ? "Play this song" : "No file to play: link one with Edit or Find file"); } }
        public void Check() {
            if (path.Length == 0) { State = "nofile"; return; }
            bool ok = false;
            try { ok = File.Exists(path); } catch (Exception) { /* deliberate: a path Windows cannot check counts as missing */ }
            State = ok ? "ok" : "missing";
        }
    }

    public class TopList : Bindable {
        string name = "", category = "";
        public string Id = Guid.NewGuid().ToString("N");
        public string Created = DateTime.Now.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
        public ObservableCollection<Song> Songs = new ObservableCollection<Song>();
        public string Name { get { return name; } set { name = (value ?? "").Trim(); Changed("Name"); } }
        public string Category { get { return category; } set { category = (value ?? "").Trim(); Changed("Category"); } }
        public int Missing { get { int n = 0; foreach (Song s in Songs) { if (s.State != "ok") n++; } return n; } }
        public string Info {
            get {
                string t = Songs.Count + (Songs.Count == 1 ? " song" : " songs");
                int m = Missing;
                if (m > 0) t += "  \u00B7  " + m + " not found";
                return t;
            }
        }
        public string MissingVisibility { get { return Missing > 0 ? "Visible" : "Collapsed"; } }
        public void Renumber() {
            for (int i = 0; i < Songs.Count; i++) Songs[i].Number = i + 1;
            Changed("Info"); Changed("Missing"); Changed("MissingVisibility");
        }
    }

    public class Track {
        public string Path { get; set; }
        public string Title { get; set; }
        public string Artist { get; set; }
        public string Folder { get; set; }
        public string ArtistLine { get { return string.IsNullOrEmpty(Artist) ? "(no artist)" : Artist; } }
        public long Size; public long Ticks;
        public string Hay, TitleKey, ArtistKey;
    }

    public class IndexJob {
        public volatile int Found;
        public volatile bool Done;
        public volatile bool Cancel;
        public string Root;
        public string Error;
        public List<Track> Result;
    }

    /// <summary>Title and artist from an MP3's ID3 tag or a FLAC's Vorbis comments.</summary>
    public static class Tags {
        static readonly Encoding Latin1 = Encoding.GetEncoding(28591);

        public static string[] Read(string path) {
            string title = null, artist = null;
            try {
                string ext = System.IO.Path.GetExtension(path).ToLowerInvariant();
                using (FileStream fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite, 4096)) {
                    if (ext == ".mp3") {
                        ReadId3v2(fs, ref title, ref artist);
                        if (string.IsNullOrEmpty(title)) ReadId3v1(fs, ref title, ref artist);
                    } else if (ext == ".flac") {
                        ReadFlac(fs, ref title, ref artist);
                    }
                }
            } catch (Exception) { /* deliberate: no readable tags; the file name fills in */ }
            return new string[] { Clean(title), Clean(artist) };
        }

        static string Clean(string s) {
            if (s == null) return "";
            int z = s.IndexOf('\0');
            if (z >= 0) s = s.Substring(0, z);
            return s.Trim();
        }

        static int ReadFully(Stream s, byte[] b, int n) {
            int got = 0;
            while (got < n) { int r = s.Read(b, got, n - got); if (r <= 0) break; got += r; }
            return got;
        }

        static void ReadId3v2(Stream s, ref string title, ref string artist) {
            byte[] h = new byte[10];
            if (ReadFully(s, h, 10) != 10 || h[0] != 'I' || h[1] != 'D' || h[2] != '3') return;
            int ver = h[3];
            long end = 10 + ((h[6] & 0x7f) << 21 | (h[7] & 0x7f) << 14 | (h[8] & 0x7f) << 7 | (h[9] & 0x7f));
            long pos = 10;
            if (ver >= 3 && (h[5] & 0x40) != 0) {
                byte[] e = new byte[4];
                if (ReadFully(s, e, 4) != 4) return;
                long es = ver == 4 ? ((e[0] & 0x7f) << 21 | (e[1] & 0x7f) << 14 | (e[2] & 0x7f) << 7 | (e[3] & 0x7f)) : (((long)e[0] << 24 | (long)e[1] << 16 | (long)e[2] << 8 | e[3]) + 4);
                pos += es;
                s.Seek(pos, SeekOrigin.Begin);
            }
            int hl = ver == 2 ? 6 : 10;
            byte[] fh = new byte[10];
            while (pos + hl < end && (string.IsNullOrEmpty(title) || string.IsNullOrEmpty(artist))) {
                if (ReadFully(s, fh, hl) != hl || fh[0] == 0) return;
                string id; long size;
                if (ver == 2) { id = Latin1.GetString(fh, 0, 3); size = fh[3] << 16 | fh[4] << 8 | fh[5]; }
                else {
                    id = Latin1.GetString(fh, 0, 4);
                    size = ver == 4 ? ((fh[4] & 0x7f) << 21 | (fh[5] & 0x7f) << 14 | (fh[6] & 0x7f) << 7 | (fh[7] & 0x7f))
                                    : ((long)fh[4] << 24 | (long)fh[5] << 16 | (long)fh[6] << 8 | fh[7]);
                }
                if (size <= 0 || pos + hl + size > end) return;
                bool isTitle = id == "TIT2" || id == "TT2", isArtist = id == "TPE1" || id == "TP1";
                if ((isTitle || isArtist) && size < 65536) {
                    byte[] b = new byte[size];
                    if (ReadFully(s, b, (int)size) != size) return;
                    string t = Text(b);
                    if (isTitle) title = t; else artist = t;
                }
                pos += hl + size;
                s.Seek(pos, SeekOrigin.Begin);
            }
        }

        static string Text(byte[] b) {
            if (b.Length < 2) return "";
            int enc = b[0], start = 1;
            Encoding e;
            switch (enc) {
                case 1:
                    if (b.Length >= 3 && b[1] == 0xFE && b[2] == 0xFF) { e = Encoding.BigEndianUnicode; start = 3; }
                    else if (b.Length >= 3 && b[1] == 0xFF && b[2] == 0xFE) { e = Encoding.Unicode; start = 3; }
                    else e = Encoding.Unicode;
                    break;
                case 2: e = Encoding.BigEndianUnicode; break;
                case 3: e = Encoding.UTF8; break;
                default: e = Latin1; break;
            }
            string t = e.GetString(b, start, b.Length - start);
            int z = t.IndexOf('\0');
            if (z >= 0) t = t.Substring(0, z);
            return t.Trim();
        }

        static void ReadId3v1(Stream s, ref string title, ref string artist) {
            if (s.Length < 128) return;
            s.Seek(-128, SeekOrigin.End);
            byte[] b = new byte[128];
            if (ReadFully(s, b, 128) != 128 || b[0] != 'T' || b[1] != 'A' || b[2] != 'G') return;
            title = Clean(Latin1.GetString(b, 3, 30));
            if (string.IsNullOrEmpty(artist)) artist = Clean(Latin1.GetString(b, 33, 30));
        }

        static void ReadFlac(Stream s, ref string title, ref string artist) {
            byte[] m = new byte[4];
            if (ReadFully(s, m, 4) != 4 || m[0] != 'f' || m[1] != 'L' || m[2] != 'a' || m[3] != 'C') return;
            byte[] bh = new byte[4];
            for (int guard = 0; guard < 64; guard++) {
                if (ReadFully(s, bh, 4) != 4) return;
                bool last = (bh[0] & 0x80) != 0;
                int type = bh[0] & 0x7f;
                int len = bh[1] << 16 | bh[2] << 8 | bh[3];
                if (type == 4 && len < 1048576) {
                    byte[] b = new byte[len];
                    if (ReadFully(s, b, len) != len) return;
                    int p = 0;
                    int vendor = BitConverter.ToInt32(b, p); p += 4 + vendor;
                    if (p + 4 > len) return;
                    int count = BitConverter.ToInt32(b, p); p += 4;
                    for (int i = 0; i < count && p + 4 <= len; i++) {
                        int l = BitConverter.ToInt32(b, p); p += 4;
                        if (l < 0 || p + l > len) return;
                        string c = Encoding.UTF8.GetString(b, p, l); p += l;
                        int eq = c.IndexOf('=');
                        if (eq <= 0) continue;
                        string k = c.Substring(0, eq).ToUpperInvariant(), v = c.Substring(eq + 1);
                        if (k == "TITLE" && string.IsNullOrEmpty(title)) title = v;
                        else if (k == "ARTIST" && string.IsNullOrEmpty(artist)) artist = v;
                    }
                    return;
                }
                s.Seek(len, SeekOrigin.Current);
                if (last) return;
            }
        }
    }

    /// <summary>The music index: every audio file under the music folder with its title and artist, kept in a cache file.</summary>
    public static class Library {
        static readonly string[] Ext = { ".mp3", ".m4a", ".flac", ".wav", ".wma", ".aac" };

        public static bool IsAudio(string path) {
            string e = System.IO.Path.GetExtension(path);
            foreach (string x in Ext) { if (string.Equals(e, x, StringComparison.OrdinalIgnoreCase)) return true; }
            return false;
        }

        /// <summary>Lower case, no accents or punctuation, "&amp;" as "and", no leading "the".</summary>
        public static string Norm(string s) {
            if (string.IsNullOrEmpty(s)) return "";
            string d = s.ToLowerInvariant().Replace("&", " and ").Normalize(NormalizationForm.FormD);
            StringBuilder sb = new StringBuilder(d.Length);
            bool space = true;
            foreach (char c in d) {
                UnicodeCategory u = CharUnicodeInfo.GetUnicodeCategory(c);
                if (u == UnicodeCategory.NonSpacingMark) continue;
                if (char.IsLetterOrDigit(c)) { sb.Append(c); space = false; }
                else if (c == '\'' || c == '\u2019') continue;
                else if (!space) { sb.Append(' '); space = true; }
            }
            string r = sb.ToString().Trim();
            if (r.StartsWith("the ")) r = r.Substring(4);
            return r;
        }

        /// <summary>Norm without bracketed extras or featured artists: "Song (Remastered 2011) [feat. X]" is "song".</summary>
        public static string Core(string s) {
            if (string.IsNullOrEmpty(s)) return "";
            StringBuilder sb = new StringBuilder(s.Length);
            int depth = 0;
            foreach (char c in s) {
                if (c == '(' || c == '[') { depth++; continue; }
                if ((c == ')' || c == ']') && depth > 0) { depth--; continue; }
                if (depth == 0) sb.Append(c);
            }
            string t = " " + sb.ToString() + " ";
            foreach (string f in new string[] { " feat. ", " feat ", " ft. ", " ft ", " featuring " }) {
                int i = t.IndexOf(f, StringComparison.OrdinalIgnoreCase);
                if (i > 0) t = t.Substring(0, i);
            }
            string r = Norm(t);
            return r.Length > 0 ? r : Norm(s);
        }

        /// <summary>Title and artist from a file name: "Artist - Title.mp3", or "03 Title.mp3" in Artist\Album\.</summary>
        public static string[] Guess(string path) {
            string n = System.IO.Path.GetFileNameWithoutExtension(path).Trim();
            string bare = n.TrimStart('0', '1', '2', '3', '4', '5', '6', '7', '8', '9');
            if (bare.Length < n.Length && bare.Length > 0 && n.Length - bare.Length <= 3 && " .-_)".IndexOf(bare[0]) >= 0) {
                bare = bare.TrimStart(' ', '.', '-', '_', ')');
                if (bare.Length > 0) n = bare;
            }
            string artist = "", title = n;
            int i = n.IndexOf(" - ");
            if (i > 0) { artist = n.Substring(0, i).Trim(); title = n.Substring(i + 3).Trim(); }
            else {
                try {
                    DirectoryInfo album = Directory.GetParent(path);
                    if (album != null && album.Parent != null && album.Parent.Parent != null) artist = album.Parent.Name;
                } catch (Exception) { /* deliberate: no artist from the folders; the title stands alone */ }
            }
            return new string[] { title, artist };
        }

        public static Track Make(string path, long size, long ticks, string title, string artist) {
            Track t = new Track();
            t.Path = path; t.Size = size; t.Ticks = ticks;
            t.Title = title ?? ""; t.Artist = artist ?? "";
            if (t.Title.Length == 0) { string[] g = Guess(path); t.Title = g[0]; if (t.Artist.Length == 0) t.Artist = g[1]; }
            string folder = "";
            try { folder = System.IO.Path.GetFileName(System.IO.Path.GetDirectoryName(path)); } catch (Exception) { /* deliberate: an odd path just has no folder name */ }
            t.Folder = folder;
            t.TitleKey = Core(t.Title);
            t.ArtistKey = Core(t.Artist);
            t.Hay = " " + Norm(t.Title + " " + t.Artist + " " + System.IO.Path.GetFileNameWithoutExtension(path) + " " + folder) + " ";
            return t;
        }

        public static List<Track> Load(string cache, string root) {
            List<Track> list = new List<Track>();
            if (!File.Exists(cache)) return list;
            using (StreamReader r = new StreamReader(cache, Encoding.UTF8)) {
                string first = r.ReadLine();
                if (first == null || !first.StartsWith("#root\t") || !string.Equals(first.Substring(6), root, StringComparison.OrdinalIgnoreCase)) return list;
                string line;
                while ((line = r.ReadLine()) != null) {
                    string[] p = line.Split('\t');
                    if (p.Length < 5) continue;
                    long size, ticks;
                    long.TryParse(p[1], out size); long.TryParse(p[2], out ticks);
                    list.Add(Make(p[0], size, ticks, p[3], p[4]));
                }
            }
            return list;
        }

        static void Save(string cache, string root, List<Track> list) {
            string tmp = cache + ".tmp";
            using (StreamWriter w = new StreamWriter(tmp, false, new UTF8Encoding(false))) {
                w.WriteLine("#root\t" + root);
                foreach (Track t in list) {
                    w.WriteLine(t.Path + "\t" + t.Size + "\t" + t.Ticks + "\t" + (t.Title ?? "").Replace('\t', ' ') + "\t" + (t.Artist ?? "").Replace('\t', ' '));
                }
            }
            if (File.Exists(cache)) File.Delete(cache);
            File.Move(tmp, cache);
        }

        public static IndexJob Start(string root, string cache) {
            IndexJob job = new IndexJob();
            job.Root = root;
            Task.Factory.StartNew(delegate { Run(job, cache); });
            return job;
        }

        static void Run(IndexJob job, string cache) {
            try {
                Dictionary<string, Track> old = new Dictionary<string, Track>(StringComparer.OrdinalIgnoreCase);
                foreach (Track t in Load(cache, job.Root)) old[t.Path] = t;
                List<Track> list = new List<Track>();
                Stack<string> todo = new Stack<string>();
                todo.Push(job.Root);
                while (todo.Count > 0) {
                    if (job.Cancel) return;
                    string d = todo.Pop();
                    try {
                        foreach (string f in Directory.GetFiles(d)) {
                            if (job.Cancel) return;
                            if (!IsAudio(f)) continue;
                            FileInfo fi = new FileInfo(f);
                            long size = 0, ticks = 0;
                            try { size = fi.Length; ticks = fi.LastWriteTimeUtc.Ticks; } catch (Exception) { /* deliberate: no size or date, so its tags are simply read again */ }
                            Track had;
                            if (old.TryGetValue(f, out had) && had.Size == size && had.Ticks == ticks) list.Add(had);
                            else { string[] tag = Tags.Read(f); list.Add(Make(f, size, ticks, tag[0], tag[1])); }
                            job.Found = list.Count;
                        }
                    } catch (Exception) { /* deliberate: a folder we may not open is skipped */ }
                    try {
                        foreach (string sub in Directory.GetDirectories(d)) {
                            try {
                                FileAttributes a = File.GetAttributes(sub);
                                if ((a & FileAttributes.System) != 0 && (a & FileAttributes.Hidden) != 0) continue;   // such as $RECYCLE.BIN
                                if ((a & FileAttributes.ReparsePoint) != 0) continue;                                 // links that could loop
                            } catch (Exception) { continue; }
                            todo.Push(sub);
                        }
                    } catch (Exception) { /* deliberate: a folder we may not open is skipped */ }
                }
                list.Sort(delegate (Track a, Track b) {
                    int c = string.Compare(a.Artist, b.Artist, StringComparison.CurrentCultureIgnoreCase);
                    return c != 0 ? c : string.Compare(a.Title, b.Title, StringComparison.CurrentCultureIgnoreCase);
                });
                try { Save(cache, job.Root, list); } catch (Exception e) { job.Error = "The index couldn't be saved: " + e.Message; }
                job.Result = list;
            } catch (Exception e) {
                job.Error = e.Message;
            } finally {
                job.Done = true;
            }
        }

        /// <summary>Tracks that have every word typed, best first: title matches, then title and artist.</summary>
        public static List<Track> Search(List<Track> all, string query, int max) {
            List<Track> hits = new List<Track>();
            if (all == null) return hits;
            string q = Norm(query);
            if (q.Length == 0) return hits;
            string[] words = q.Split(' ');
            string qc = Core(query);
            List<KeyValuePair<int, Track>> scored = new List<KeyValuePair<int, Track>>();
            foreach (Track t in all) {
                bool ok = true;
                foreach (string w in words) { if (t.Hay.IndexOf(w, StringComparison.Ordinal) < 0) { ok = false; break; } }
                if (!ok) continue;
                int score = 0;
                if (t.TitleKey == qc) score += 100;
                else if (t.TitleKey.Length > 0 && (" " + q + " ").Contains(" " + t.TitleKey + " ")) score += 60;
                else if (t.TitleKey.StartsWith(q)) score += 40;
                if (t.ArtistKey.Length > 0 && (" " + q + " ").Contains(" " + t.ArtistKey + " ")) score += 30;
                if (t.Path.EndsWith(".mp3", StringComparison.OrdinalIgnoreCase)) score += 1;
                scored.Add(new KeyValuePair<int, Track>(score, t));
            }
            scored.Sort(delegate (KeyValuePair<int, Track> a, KeyValuePair<int, Track> b) {
                if (a.Key != b.Key) return b.Key.CompareTo(a.Key);
                int c = string.Compare(a.Value.Title, b.Value.Title, StringComparison.CurrentCultureIgnoreCase);
                return c != 0 ? c : string.Compare(a.Value.Artist, b.Value.Artist, StringComparison.CurrentCultureIgnoreCase);
            });
            for (int i = 0; i < scored.Count && i < max; i++) hits.Add(scored[i].Value);
            return hits;
        }

        /// <summary>The file for a song, but only when the match is clear: the same title, and the same artist when one is given.</summary>
        public static Track Best(List<Track> all, string title, string artist) {
            if (all == null) return null;
            string tk = Core(title), ak = Core(artist);
            if (tk.Length == 0) return null;
            List<Track> same = new List<Track>();
            foreach (Track t in all) { if (t.TitleKey == tk) same.Add(t); }
            if (same.Count == 0) return null;
            if (ak.Length > 0) {
                Track pick = null;
                foreach (Track t in same) {
                    if (t.ArtistKey.Length == 0) continue;
                    if (t.ArtistKey == ak || t.ArtistKey.Contains(ak) || ak.Contains(t.ArtistKey)) {
                        if (pick == null || (t.Path.EndsWith(".mp3", StringComparison.OrdinalIgnoreCase) && !pick.Path.EndsWith(".mp3", StringComparison.OrdinalIgnoreCase))) pick = t;
                    }
                }
                return pick;
            }
            return same.Count == 1 ? same[0] : null;
        }
    }
}
'@
}

# ---------------------------------------------------------------------------
#  Small helpers
# ---------------------------------------------------------------------------
$script:Inv = [Globalization.CultureInfo]::InvariantCulture
$script:Dot = [string][char]0x00B7

function Write-AppLog {
    param([string]$Message)
    try { Add-Content -LiteralPath $script:LogPath -Value ('{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message) -Encoding UTF8 }
    catch { Write-Verbose "Couldn't write the log: $($_.Exception.Message)" }
}

function Get-AssetImage {
    <# A frozen image for a WPF Image or window Icon, or $null if the asset is missing. #>
    param([string]$Name)
    $path = Join-Path $script:AssetsDir $Name
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    if ($Name -like '*.ico') { return [Windows.Media.Imaging.BitmapFrame]::Create((New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))), 'None', 'OnLoad') }   # every size of the .ico, so the taskbar and title bar get a sharp, full-size icon
    $img = New-Object Windows.Media.Imaging.BitmapImage
    $img.BeginInit()
    $img.StreamSource = New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))
    $img.CacheOption = 'OnLoad'
    $img.EndInit(); $img.Freeze()
    return $img
}

function Get-AppSetting {
    <# Settings from settings.json in the data folder, with the defaults for anything unset. #>
    $s = [ordered]@{
        Look        = 'System'    # Light, Dark or System (the same as Windows)
        MusicFolder = ''          # where Find my songs looks; empty until you pick one
        AutoLink    = $true       # link missing songs to files in the music folder by themselves
        Volume      = 80          # the player's volume, 0 to 100
        LastList    = ''          # the list that was open
        PlaylistDir = ''          # where the last playlist was saved
        Window      = ''          # where the window was last: left,top,width,height,maximised
    }
    if (Test-Path -LiteralPath $script:SettingsPath) {
        try {
            $j = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) {
                if (-not $s.Contains($p.Name)) { continue }
                if ($p.Name -eq 'AutoLink') { $s[$p.Name] = [bool]$p.Value }
                elseif ($p.Name -eq 'Volume') { try { $s[$p.Name] = [Math]::Max(0, [Math]::Min(100, [int]$p.Value)) } catch { Write-Verbose 'bad number' } }
                else { $s[$p.Name] = [string]$p.Value }
            }
        } catch { Write-AppLog "settings.json couldn't be read: $($_.Exception.Message)" }
    }
    return $s
}

function Save-AppSetting {
    try {
        ConvertTo-Json -InputObject ([pscustomobject]$script:Settings) -Depth 3 | Set-Content -LiteralPath $script:SettingsPath -Encoding UTF8
    } catch { Write-AppLog "settings.json couldn't be saved: $($_.Exception.Message)" }
}

function Get-MusicFolder {
    $f = [string]$script:Settings.MusicFolder
    if ($f.Trim()) { return [Environment]::ExpandEnvironmentVariables($f.Trim()) }
    return ''
}

function Format-Clock([double]$Seconds) {
    <# 3:05 #>
    if ($Seconds -lt 0 -or [double]::IsNaN($Seconds)) { $Seconds = 0 }
    $t = [TimeSpan]::FromSeconds([Math]::Floor($Seconds))
    if ($t.TotalHours -ge 1) { return ('{0}:{1:00}:{2:00}' -f [int][Math]::Floor($t.TotalHours), $t.Minutes, $t.Seconds) }
    return ('{0}:{1:00}' -f $t.Minutes, $t.Seconds)
}

function Get-SafeName([string]$Name, [int]$MaxLength = 100) {
    <# A file name Windows accepts: no \ / : * ? " < > | and no trailing dots or spaces. #>
    $bad = [IO.Path]::GetInvalidFileNameChars()
    $sb = New-Object Text.StringBuilder
    foreach ($ch in ([string]$Name).ToCharArray()) { if ($bad -notcontains $ch) { [void]$sb.Append($ch) } }
    $n = ($sb.ToString() -replace '\s+', ' ').Trim().TrimEnd('.').Trim()
    if ($n.Length -gt $MaxLength) { $n = $n.Substring(0, $MaxLength).Trim() }
    if (-not $n) { $n = 'My Top 10' }
    return $n
}

function Get-Plural([int]$Count, [string]$One, [string]$Many) {
    if ($Count -eq 1) { return "1 $One" }
    return ('{0:N0} {1}' -f $Count, $Many)
}

# ---------------------------------------------------------------------------
#  Look: Light, Dark or System (follow Windows, the default), used from the next start.
#  The colour is $script:AccentColour at the top; there is no colour setting.
# ---------------------------------------------------------------------------
$script:Settings = Get-AppSetting
$script:StartLook = $script:Settings.Look
function Test-DarkLook {
    switch ($script:Settings.Look) {
        'Dark' { return $true }
        'Light' { return $false }
        default {
            try { return ([int](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0) }
            catch { return $false }  # deliberate: the Windows light/dark setting cannot be read, so the light look
        }
    }
}
$script:Dark = Test-DarkLook
if ($env:MT_LOOK -eq 'Dark') { $script:Dark = $true } elseif ($env:MT_LOOK -eq 'Light') { $script:Dark = $false }   # only for screenshots
function Get-Mix([string]$A, [string]$B, [double]$Part) {
    <# Colour A mixed with colour B: Part 0 is all B, 1 is all A. #>
    $ca = [Windows.Media.ColorConverter]::ConvertFromString($A); $cb = [Windows.Media.ColorConverter]::ConvertFromString($B)
    $m = { param($x, $y) [byte][Math]::Round($x * $Part + $y * (1 - $Part)) }
    return '#{0:X2}{1:X2}{2:X2}' -f (& $m $ca.R $cb.R), (& $m $ca.G $cb.G), (& $m $ca.B $cb.B)
}
$tint = if ($script:Dark) {
    @{ Accent = (Get-Mix $script:AccentColour '#FFFFFF' 0.55); Select = (Get-Mix $script:AccentColour '#101618' 0.42); Hover = (Get-Mix $script:AccentColour '#101618' 0.2); Band = (Get-Mix $script:AccentColour '#101618' 0.22) }
} else {
    @{ Accent = $script:FillColour; Select = (Get-Mix $script:AccentColour '#FFFFFF' 0.18); Hover = (Get-Mix $script:AccentColour '#FFFFFF' 0.08); Band = (Get-Mix $script:AccentColour '#FFFFFF' 0.14) }
}
$script:Palette = if ($script:Dark) {
    @{ Page = '#101618'; Card = '#182023'; Line = '#2A3538'; ScrollThumb = '#2A3538'; Ink = '#E3EDEF'; Soft = '#94A7AB'; AccentInk = '#FFFFFF'
       Field = '#0D1214'; Good = '#5CC79A'; Warn = '#E8A93E'; Bad = '#F07178'; Shade = '#0A0E0F'; WaveOut = '#4A5A5E' }
} else {
    @{ Page = '#F0F5F6'; Card = '#FFFFFF'; Line = '#D2DFE1'; ScrollThumb = '#798B8E'; Ink = '#142225'; Soft = '#53676B'; AccentInk = '#FFFFFF'
       Field = '#FFFFFF'; Good = '#1F7A4D'; Warn = '#9A5B00'; Bad = '#B3261E'; Shade = '#E0EBED'; WaveOut = '#B5C4C7' }
}
foreach ($k in $tint.Keys) { $script:Palette[$k] = $tint[$k] }
$script:Palette['Fill'] = $script:FillColour   # buttons, ticks and marks: white text on it stays readable in both looks
$script:BrushConv = New-Object Windows.Media.BrushConverter
function Get-Brush([string]$Key) { return $script:BrushConv.ConvertFromString($script:Palette[$Key]) }

function Set-TitleBar([Windows.Window]$Window) {
    <# A dark title bar in the dark look (Windows 10 20H1 and later; older Windows ignores it). #>
    if (-not $script:Dark) { return }
    try {
        if (-not ('MtDwm' -as [type])) { Add-Type -Namespace '' -Name 'MtDwm' -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr h, int a, ref int v, int s);' }
        $h = (New-Object Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
        $on = 1; [void][MtDwm]::DwmSetWindowAttribute($h, 20, [ref]$on, 4)
    } catch { Write-Verbose 'no dark title bar' }
}

function Expand-Xaml([string]$Xaml) {
    <# Puts the look's colours into a window's XAML ({Page}, {Ink} ...) and the shared styles in place of STYLES. #>
    $Xaml = $Xaml.Replace('STYLES', $script:Styles)
    foreach ($k in $script:Palette.Keys) { $Xaml = $Xaml.Replace("{$k}", $script:Palette[$k]) }
    return $Xaml
}

function New-XamlWindow {
    param([Parameter(Mandatory)][string]$Xaml, [Windows.Window]$Owner)
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml](Expand-Xaml $Xaml))))
    if ($Owner) { $w.Owner = $Owner; $w.Icon = $Owner.Icon }
    elseif ($script:AppIcon) { $w.Icon = $script:AppIcon }
    $w.Add_SourceInitialized({ Set-TitleBar $this })
    return $w
}
$script:AppIcon = Get-AssetImage 'My-Top-10s.ico'


# Shared styles: rounded buttons (normal, accent and round), slim scroll bars (as the Home Launcher's),
# text boxes, tick boxes, round choice buttons, drop-down lists, list rows, menus, sliders and progress bars.
$script:Styles = @'
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="Padding" Value="14,6"/><Setter Property="Margin" Value="0,0,8,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Background" Value="{Select}"/><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Accent" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="{Fill}"/><Setter Property="Foreground" Value="{AccentInk}"/><Setter Property="BorderBrush" Value="{Fill}"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderThickness="0" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.88"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Opacity" Value="0.7"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Small" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="10,4"/><Setter Property="Margin" Value="0,0,6,0"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="SmallAccent" TargetType="Button" BasedOn="{StaticResource Accent}">
      <Setter Property="Padding" Value="10,4"/><Setter Property="Margin" Value="0,0,6,0"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="Round" TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Width" Value="40"/><Setter Property="Height" Value="40"/>
      <Setter Property="FontFamily" Value="Segoe MDL2 Assets"/><Setter Property="FontSize" Value="15"/><Setter Property="Margin" Value="3,0"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="Transparent" CornerRadius="20" RenderTransformOrigin="0.5,0.5"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Background" Value="{Select}"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.92" ScaleY="0.92"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.4"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="BigRound" TargetType="Button" BasedOn="{StaticResource Round}">
      <Setter Property="Width" Value="52"/><Setter Property="Height" Value="52"/><Setter Property="FontSize" Value="20"/><Setter Property="Foreground" Value="{AccentInk}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{Fill}" CornerRadius="26" RenderTransformOrigin="0.5,0.5"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.88"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Opacity" Value="0.7"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.94" ScaleY="0.94"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.4"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="BuThumb" TargetType="Thumb">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb">
        <Border x:Name="T" CornerRadius="4" Background="{ScrollThumb}"/>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="T" Property="Background" Value="{Soft}"/></Trigger>
          <Trigger Property="IsDragging" Value="True"><Setter TargetName="T" Property="Background" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="BuPage" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/><Setter Property="IsTabStop" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Background" Value="Transparent"/>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Vertical">
          <Setter Property="Width" Value="12"/><Setter Property="MinWidth" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" IsDirectionReversed="True" Width="6" HorizontalAlignment="Center" Margin="0,3">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Width" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Height" Value="12"/><Setter Property="MinHeight" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" Height="6" VerticalAlignment="Center" Margin="3,0">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageLeftCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageRightCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Height" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style x:Key="SlFill" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/><Setter Property="IsTabStop" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Height="4" CornerRadius="2" Background="{Accent}"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="SlThumb" TargetType="Thumb">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb">
        <Ellipse x:Name="E" Width="14" Height="14" Fill="{Accent}" Stroke="{Card}" StrokeThickness="2"/>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="E" Property="Width" Value="16"/><Setter TargetName="E" Property="Height" Value="16"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="Slider">
      <Setter Property="Cursor" Value="Hand"/><Setter Property="IsMoveToPointEnabled" Value="True"/><Setter Property="Focusable" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Slider">
        <Grid Height="20" Background="Transparent">
          <Border Height="4" CornerRadius="2" Background="{Line}" VerticalAlignment="Center"/>
          <Track x:Name="PART_Track">
            <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource SlFill}" Command="Slider.DecreaseLarge"/></Track.DecreaseRepeatButton>
            <Track.Thumb><Thumb Style="{StaticResource SlThumb}"/></Track.Thumb>
            <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="Slider.IncreaseLarge"/></Track.IncreaseRepeatButton>
          </Track>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ProgressBar">
      <Setter Property="Height" Value="4"/><Setter Property="Minimum" Value="0"/><Setter Property="Maximum" Value="100"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ProgressBar">
        <Grid>
          <Border x:Name="PART_Track" CornerRadius="2" Background="{Line}"/>
          <Border x:Name="PART_Indicator" CornerRadius="2" Background="{Accent}" HorizontalAlignment="Left"/>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="{Field}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="CaretBrush" Value="{Ink}"/><Setter Property="Padding" Value="8,0"/><Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ComboToggle" TargetType="ToggleButton">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ToggleButton">
        <Border x:Name="B" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6">
          <TextBlock Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="{Soft}" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,10,0"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Height" Value="32"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBox">
        <Grid>
          <ToggleButton Style="{StaticResource ComboToggle}" Focusable="False" ClickMode="Press"
                        IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"/>
          <ContentPresenter Content="{TemplateBinding SelectionBoxItem}" Margin="10,0,28,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
          <Popup IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
            <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4" Margin="0,4,0,0"
                    MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
              <ScrollViewer MaxHeight="420" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
            </Border>
          </Popup>
        </Grid>
        <ControlTemplate.Triggers><Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger></ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="4"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="Padding" Value="0"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="6" Margin="0,0,0,2"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="RadioButton">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,8,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Ring" Width="18" Height="18" CornerRadius="9" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <Ellipse x:Name="Dot" Width="8" Height="8" Fill="{AccentInk}" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center" TextElement.Foreground="{TemplateBinding Foreground}"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Ring" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Ring" Property="Background" Value="{Fill}"/><Setter TargetName="Ring" Property="BorderBrush" Value="{Fill}"/>
            <Setter TargetName="Dot" Property="Visibility" Value="Visible"/>
          </Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Box" Width="18" Height="18" CornerRadius="4" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <TextBlock x:Name="Tick" Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="11" Foreground="{AccentInk}" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center" TextElement.Foreground="{TemplateBinding Foreground}"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Box" Property="Background" Value="{Fill}"/><Setter TargetName="Box" Property="BorderBrush" Value="{Fill}"/>
            <Setter TargetName="Tick" Property="Visibility" Value="Visible"/>
          </Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ContextMenu">
      <Setter Property="Background" Value="{Card}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ContextMenu">
        <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4"><StackPanel IsItemsHost="True"/></Border>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="MenuItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="MenuItem">
        <Border x:Name="Bd" Background="Transparent" CornerRadius="4" Padding="12,6"><ContentPresenter ContentSource="Header"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="Bd" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Bd" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="Separator">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Separator"><Border Height="1" Background="{Line}" Margin="6,4"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="8"/>
    </Style>
    <Style x:Key="Section" TargetType="TextBlock">
      <Setter Property="FontSize" Value="13"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Foreground" Value="{Accent}"/><Setter Property="Margin" Value="0,18,0,6"/>
    </Style>
    <Style TargetType="ToolTip">
      <Setter Property="Background" Value="{Card}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
    </Style>
'@

#region MESSAGES
# ---------------------------------------------------------------------------
#  Messages and questions in the app's own look (not Windows' grey MessageBox)
# ---------------------------------------------------------------------------
$script:MessageXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="Height" Width="580" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <TextBlock x:Name="MsgText" TextWrapping="Wrap" LineHeight="21"/>
    <CheckBox x:Name="MsgCheck" Margin="0,16,0,0" Visibility="Collapsed"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="MsgYes" Style="{StaticResource Accent}" MinWidth="84" IsDefault="True"/>
      <Button x:Name="MsgNo" MinWidth="84" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@

function Show-AppMessage {
    <# A message, or a question (with -NoText: $true for the first button). #>
    param([Parameter(Mandatory)][string]$Text, [string]$Title = $script:AppName, [string]$YesText = 'OK', [string]$NoText, [string]$CheckText,
          [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    if (-not $Owner) { $w.WindowStartupLocation = 'CenterScreen' }
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo')
    $yes.Content = $YesText
    if ($NoText) { $no.Content = $NoText } else { $no.Visibility = 'Collapsed'; $yes.Margin = '0'; $yes.IsCancel = $true }
    $script:MsgAnswer = $false; $script:MsgChecked = $false
    $chk = $w.FindName('MsgCheck')
    if ($CheckText) { $chk.Content = $CheckText; $chk.Visibility = 'Visible' }
    $yes.Add_Click({ $script:MsgAnswer = $true; $script:MsgChecked = [bool]$chk.IsChecked; [Windows.Window]::GetWindow($this).Close() })
    $no.Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
    return $script:MsgAnswer
}
#endregion MESSAGES

#region ABOUT-BOX
# ---------------------------------------------------------------------------
#  About box (house style): logo, name, version, the one-line description,
#  the copyright and MIT licence, the repo link and where settings live.
# ---------------------------------------------------------------------------
$script:AboutXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="WidthAndHeight" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="13" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="24" MaxWidth="580">
    <StackPanel Orientation="Horizontal">
      <Image x:Name="AboutLogo" Width="64" Height="64" Margin="0,0,16,0" RenderOptions.BitmapScalingMode="HighQuality"/>
      <StackPanel VerticalAlignment="Center">
        <TextBlock x:Name="AboutName" FontSize="20" FontWeight="SemiBold" TextWrapping="Wrap"/>
        <TextBlock x:Name="AboutVersion" Foreground="{Soft}"/>
      </StackPanel>
    </StackPanel>
    <TextBlock x:Name="AboutDescription" TextWrapping="Wrap" Margin="0,14,0,0"/>
    <TextBlock x:Name="AboutWhat" TextWrapping="Wrap" Margin="0,10,0,0"/>
    <TextBlock x:Name="AboutData" TextWrapping="Wrap" Margin="0,10,0,0" Foreground="{Soft}"/>
    <TextBlock Margin="0,10,0,0"><Hyperlink x:Name="AboutRepo" Foreground="{Accent}"><Run x:Name="AboutRepoText"/></Hyperlink></TextBlock>
    <TextBlock x:Name="AboutCopyright" Margin="0,4,0,0" Foreground="{Soft}"/>
    <Button x:Name="AboutClose" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,16,0,0" IsDefault="True" IsCancel="True"/>
  </StackPanel>
</Window>
'@

function Show-About {
    param([Windows.Window]$Owner)
    $w = New-XamlWindow $script:AboutXaml $Owner
    $w.Title = "About $script:AppName"
    $w.FindName('AboutLogo').Source       = Get-AssetImage 'My-Top-10s.png'
    $w.FindName('AboutName').Text         = $script:AppName
    $w.FindName('AboutVersion').Text      = "Version $script:AppVersion"
    $w.FindName('AboutDescription').Text  = "$script:Description."
    $w.FindName('AboutWhat').Text         = 'Make lists of your ten favourite songs for anything you like, grouped by category. Play them from number 1, count them down from 10 to 1, turn them into playlists, print them or save them as pictures to share.'
    $w.FindName('AboutData').Text         = "Your lists and settings: $script:DataDir`nThe music index (a cache, safe to delete): $script:LocalDir`nMy Top 10s doesn't use the internet: everything stays on your PC."
    $w.FindName('AboutRepoText').Text     = $script:RepoUrl
    $w.FindName('AboutRepo').NavigateUri  = [Uri]$script:RepoUrl
    $w.FindName('AboutRepo').Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
    $w.FindName('AboutCopyright').Text    = "$script:Copyright  $script:Dot  MIT licence"
    $w.FindName('AboutClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}
#endregion ABOUT-BOX

# ---------------------------------------------------------------------------
#  Help
# ---------------------------------------------------------------------------
$script:HelpText = @'
=== Getting started
## What it does
My Top 10s keeps lists of your ten favourite songs: your top 10 TV themes, 80s songs, chill-out tracks, or anything else you like. Each song is linked to its music file, so you can play a list, count it down from 10 to 1, make a playlist from it, print it, or save it as a picture to share.
## Your lists
The lists are on the left, grouped by category. Click one to open it on the right.
- Type in the box above them to find a list by its name, its category or any song in it; Clear (or Esc) empties the box.
- New list makes a list: give it a name and a category (type a new one, or click one you already have).
- Rename / category changes them later, and Delete list deletes the list after asking (your music files are never touched).
- Categories... lists your categories: add one, rename one (its lists move with it) or remove one (its lists move to Other).

=== Songs
## Adding a song
A list holds ten songs at most, numbered 1 to 10. Add song asks for the title, the artist, the music file and a note if you want one (why it's in your top 10, where you first heard it ...).
- The music file: Browse... picks a file anywhere; Find in my music... looks for it in your music folder (see Find my songs).
- Pick a file first and the title and artist are filled in from it.
## Missing files
Songs whose file isn't linked yet say No file linked; songs whose file has gone (moved, renamed, or on a drive that isn't connected) say File not found. The status bar at the bottom counts the songs not found in all your lists.
## Changing the order
- Click a song, then use the buttons under the list: Move up and Move down, Edit, Find file, and Remove (asks first; the file is never touched).
- Double-click a song to edit it.
- You can also drag a song up or down to a new place, or use Ctrl+Up and Ctrl+Down.
- Right-click a song for the same choices: Find file in my music... finds its file in your music folder, and Remove from this list... takes it out of the list (asks first; the file is never touched).
## Find my songs
Pick your music folder in Settings. My Top 10s reads it once in the background (every folder inside it too) and keeps what it found, so later searches are instant. It reads each song's title and artist from its tags (MP3 and FLAC), or from its file name such as "Artist - Title.mp3", or from Artist\Album\ folders.
- Find file (or Find in my music... when adding a song) opens a search: type any words from the title or artist, and the best matches come first. Use this file links it.
- If the search can't find it, Browse for a file... lets you pick the file yourself.
- Missing songs are linked by themselves: when a song has no file, or its file has gone, and your music folder has a song with the same title by the same artist, it's linked (you can turn this off in Settings).
- Read my music again in Settings, or in the search, reads the folder afresh after you've added music.

=== Playing
## Playing a list
- The play button on each song plays just that song.
- Play plays the list from number 1 to number 10.
- Countdown plays it from number 10 down to number 1, like a chart show, with the number showing in the player.
- Songs with no file are skipped.
## The player
The player at the bottom shows what's playing, with Previous, Play/Pause, Stop and Next (after a single song, they play the song above or below it; with nothing playing, Next starts the list), and a bar you can drag to move through the song.
- The volume slider beside them sets how loud it plays (it's remembered for next time); the speaker button turns the sound off and back on.
- Space plays or pauses when you aren't typing in a box.
Songs are played by Windows itself, so anything Windows can play works: MP3, M4A, WMA, WAV, FLAC and AAC.

=== Sharing
## Make a playlist
Make playlist saves the list as a playlist that music players can open: choose Number 1 first or Countdown (10 to 1), then where to save it. .m3u8 (the default) suits most players and keeps any letters; .m3u is for older players. Songs with no file are left out.
## Print and save as picture
- Print prints the list (numbers, titles, artists and notes) on the printer you choose.
- Save as picture saves the list as a PNG picture in emerald green, ready to send to friends or put on social media.
## Import old lists
Import lists... reads lists you already have:
- Text files (.txt) and Word documents (.docx): one song per line, such as "Artist - Title", "1. Artist - Title" or "Title by Artist". A line on its own above a run of songs, such as "My top 10 TV themes", starts a new list with that name, so one file can hold many lists.
- Spreadsheets saved as .csv: with headings such as Title, Artist, Note, List and Category, or just two columns: artist, title.
- Playlists (.m3u and .m3u8): every song, with its file already linked.
Before anything is added you see the lists found: untick any you don't want, choose whether lines are "Artist - Title" or "Title - Artist", and pick the category. A list longer than ten songs keeps its first ten.

=== More
## Keyboard
- F1: this Help.
- Space: play or pause.
- Ctrl+Up and Ctrl+Down: move the chosen song.
- Delete: remove the chosen song (asks first).
- Esc in a search box: clear it.
## Settings
- Your music folder (Browse picks it; Open shows it; Clear empties the box).
- How much of your music has been read, with Read my music again.
- Whether missing songs are linked by themselves.
- The look: Light, Dark or the same as Windows (the start setting), used from the next start.
- Settings stays open after Save; Close shuts it.
## Where your lists are kept
Your lists and settings are kept on this PC in %APPDATA%\My Top 10s (lists.json and settings.json). Each time the lists are saved, the copy before is kept as lists.previous.json. The music index is in %LOCALAPPDATA%\My Top 10s: it's only a cache, and is made again if you delete it. About shows the full paths. My Top 10s doesn't use the internet.
'@

function Show-Help {
    <# Help, one page per topic (buttons along the top). -Topic opens a page, such as More. #>
    param([string]$Topic = 'Getting started', $Owner = $script:Window)
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1100" Height="880" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14.5" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="24,18,24,16">
    <WrapPanel x:Name="HelpTabs" DockPanel.Dock="Top" Margin="0,0,0,14"/>
    <Button x:Name="HelpClose" DockPanel.Dock="Bottom" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,14,0,0" IsCancel="True" IsDefault="True"/>
    <Border BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="0,10,0,0">
      <ScrollViewer x:Name="HelpScroll" VerticalScrollBarVisibility="Auto"><StackPanel x:Name="HelpHost" Margin="0,0,14,0" MaxWidth="880" HorizontalAlignment="Left"/></ScrollViewer>
    </Border>
  </DockPanel>
</Window>
'@
    $w = New-XamlWindow $x $Owner
    $w.Title = "$script:AppName Help"
    $pages = [ordered]@{}
    $name = ''
    foreach ($line in ($script:HelpText -split "`r?`n")) {
        if ($line -match '^=== (.+)$') { $name = $Matches[1]; $pages[$name] = New-Object System.Collections.Generic.List[string]; continue }
        if ($name) { $pages[$name].Add($line) }
    }
    $state = @{ Window = $w; Pages = $pages; Host = $w.FindName('HelpHost'); Scroll = $w.FindName('HelpScroll'); Tabs = $w.FindName('HelpTabs'); Buttons = @{} }
    $state.Show = {
        param($st, [string]$Page)
        $hostPanel = $st.Host
        $hostPanel.Children.Clear()
        foreach ($k in $st.Buttons.Keys) {
            $b = $st.Buttons[$k]
            if ($k -eq $Page) { $b.Style = $st.Window.FindResource('Accent') } else { $b.ClearValue([Windows.FrameworkElement]::StyleProperty) }
        }
        $title = New-Object Windows.Controls.TextBlock
        $title.Text = $Page; $title.FontSize = 22; $title.FontWeight = 'SemiBold'; $title.Margin = '0,0,0,4'
        [void]$hostPanel.Children.Add($title)
        foreach ($line in $st.Pages[$Page]) {
            if (-not $line.Trim()) { continue }
            $tb = New-Object Windows.Controls.TextBlock
            $tb.TextWrapping = 'Wrap'; $tb.LineHeight = 22
            if ($line -match '^## (.+)$') {
                $tb.Text = $Matches[1]; $tb.FontWeight = 'SemiBold'; $tb.FontSize = 16; $tb.Foreground = Get-Brush 'Accent'; $tb.Margin = '0,16,0,6'
                [void]$hostPanel.Children.Add($tb); continue
            }
            $mark = ''
            if ($line -match '^(\d+)\. (.+)$') { $mark = "$($Matches[1])."; $line = $Matches[2] }
            elseif ($line -match '^- (.+)$') { $mark = [string][char]0x2022; $line = $Matches[1] }
            if ($mark) {
                $row = New-Object Windows.Controls.DockPanel
                $row.Margin = '6,2,0,4'
                $m = New-Object Windows.Controls.TextBlock
                $m.Text = $mark; $m.Width = 26; $m.Foreground = Get-Brush 'Accent'; $m.FontWeight = 'SemiBold'; $m.LineHeight = 22
                [Windows.Controls.DockPanel]::SetDock($m, 'Left')
                $tb.Text = $line
                [void]$row.Children.Add($m); [void]$row.Children.Add($tb)
                [void]$hostPanel.Children.Add($row); continue
            }
            $tb.Text = $line; $tb.Margin = '0,0,0,6'
            [void]$hostPanel.Children.Add($tb)
        }
        $st.Scroll.ScrollToTop()
    }
    foreach ($p in $pages.Keys) {
        $b = New-Object Windows.Controls.Button
        $b.Content = $p; $b.Margin = '0,0,8,8'; $b.MinWidth = 90; $b.Tag = @{ St = $state; Page = $p }
        $b.Add_Click({ & $this.Tag.St.Show $this.Tag.St $this.Tag.Page })
        $state.Buttons[$p] = $b
        [void]$state.Tabs.Children.Add($b)
    }
    if (-not $pages.Contains($Topic)) { $Topic = @($pages.Keys)[0] }
    & $state.Show $state $Topic
    $w.FindName('HelpClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}

#region DATA
# ---------------------------------------------------------------------------
#  The lists: lists.json in the data folder. Saved after every change; the
#  copy before is kept as lists.previous.json.
# ---------------------------------------------------------------------------
$script:Lists = New-Object 'System.Collections.ObjectModel.ObservableCollection[MyTop10s.TopList]'
$script:Categories = New-Object 'System.Collections.Generic.List[string]'

function New-SongItem {
    param([string]$Title, [string]$Artist, [string]$Path, [string]$Note)
    $s = New-Object MyTop10s.Song
    $s.Title = $Title; $s.Artist = $Artist; $s.Path = $Path; $s.Note = $Note
    $s.Check()
    return $s
}

function Add-Category([string]$Name) {
    $n = ([string]$Name).Trim()
    if (-not $n) { return }
    foreach ($c in $script:Categories) { if ($c -eq $n) { return } }
    $script:Categories.Add($n)
    $script:Categories.Sort([StringComparer]::CurrentCultureIgnoreCase)
}

function Import-TopLists {
    if (-not (Test-Path -LiteralPath $script:ListsPath)) { return }
    $j = Get-Content -LiteralPath $script:ListsPath -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($c in @($j.Categories)) { if ($c) { Add-Category ([string]$c) } }
    foreach ($l in @($j.Lists)) {
        if (-not $l) { continue }
        $t = New-Object MyTop10s.TopList
        if ($l.Id) { $t.Id = [string]$l.Id }
        if ($l.Created) { $t.Created = [string]$l.Created }
        $t.Name = [string]$l.Name
        $t.Category = if ($l.Category) { [string]$l.Category } else { 'Other' }
        foreach ($s in @($l.Songs)) {
            if (-not $s) { continue }
            if ($t.Songs.Count -ge $script:MaxSongs) { break }
            $t.Songs.Add((New-SongItem ([string]$s.Title) ([string]$s.Artist) ([string]$s.Path) ([string]$s.Note)))
        }
        $t.Renumber()
        Add-Category $t.Category
        $script:Lists.Add($t)
    }
}

function Save-TopLists {
    $data = [ordered]@{
        Version    = 1
        App        = "$script:AppName $script:AppVersion"
        Categories = @($script:Categories)
        Lists      = @(foreach ($l in $script:Lists) {
                [ordered]@{
                    Id = $l.Id; Name = $l.Name; Category = $l.Category; Created = $l.Created
                    Songs = @(foreach ($s in $l.Songs) { [ordered]@{ Title = $s.Title; Artist = $s.Artist; Path = $s.Path; Note = $s.Note } })
                }
            })
    }
    try {
        $json = ConvertTo-Json -InputObject ([pscustomobject]$data) -Depth 8
        $tmp = "$script:ListsPath.tmp"
        [IO.File]::WriteAllText($tmp, $json, (New-Object Text.UTF8Encoding $false))
        if (Test-Path -LiteralPath $script:ListsPath) { Copy-Item -LiteralPath $script:ListsPath -Destination (Join-Path $script:DataDir 'lists.previous.json') -Force }
        Move-Item -LiteralPath $tmp -Destination $script:ListsPath -Force
    } catch {
        Write-AppLog "lists.json couldn't be saved: $($_.Exception.Message)"
        Set-Status "Your lists couldn't be saved: $($_.Exception.Message)" 'Bad'
    }
}
#endregion DATA

#region IMPORT
# ---------------------------------------------------------------------------
#  Import: lists from .txt, .docx, .csv and .m3u/.m3u8 files. Each file gives
#  one or more blocks: @{ Name; Category; Items = @{ Raw; Title; Artist; Note; Path } }.
# ---------------------------------------------------------------------------
$script:NumberRx = '^\s*(?:no\.?\s*|#)?\d{1,2}\s*(?:[.):\-\u2013]\s*|\s+)'
$script:SepRx = '\s+[-\u2013\u2014]\s+|\t+'

function ConvertFrom-SongLine {
    <# One line of text as a song: "Artist - Title", "Title by Artist" or "Title" (TitleFirst swaps the dash order). #>
    param([string]$Line, [bool]$TitleFirst, [bool]$Numbered)
    $t = ([string]$Line).Trim()
    if ($Numbered) { $t = ($t -replace $script:NumberRx, '').Trim() }
    $quote = '^["\u201C\u201D'']+|["\u201C\u201D'']+$'
    $parts = [regex]::Split($t, $script:SepRx, 'IgnoreCase') | Where-Object { $_.Trim() }
    $title = $t; $artist = ''; $note = ''
    if (@($parts).Count -ge 2) {
        $a = ([string]$parts[0]).Trim(); $b = ([string]$parts[1]).Trim()
        if (@($parts).Count -ge 3) { $note = (@($parts)[2..(@($parts).Count - 1)] -join ' - ').Trim() }
        if ($TitleFirst) { $title = $a; $artist = $b } else { $artist = $a; $title = $b }
    } elseif ($t -match '^(.+?)\s+by\s+(.+)$') {
        $title = $Matches[1]; $artist = $Matches[2]
    }
    return @{ Raw = $Line; Title = ($title -replace $quote, '').Trim(); Artist = ($artist -replace $quote, '').Trim(); Note = $note; Path = '' }
}

function Test-SongLine([string]$Line) {
    <# Does a line look like a song (has a separator or a number in front)? #>
    return ($Line -match $script:SepRx -or $Line -match $script:NumberRx -or $Line -match '\s+by\s+')
}

function Split-ImportText {
    <# Lines of text as blocks: a short line on its own above a run of songs starts a new list with that name. #>
    param([string[]]$Lines, [string]$DefaultName, [bool]$TitleFirst)
    $clean = @($Lines | ForEach-Object { ([string]$_).TrimEnd() })
    $blocks = New-Object Collections.ArrayList
    $cur = $null; $prevBlank = $true
    for ($i = 0; $i -lt $clean.Count; $i++) {
        $line = $clean[$i].Trim()
        if (-not $line) { $prevBlank = $true; continue }
        $next = ''
        for ($k = $i + 1; $k -lt $clean.Count; $k++) { if ($clean[$k].Trim()) { $next = $clean[$k].Trim(); break } }
        $isHead = (-not (Test-SongLine $line)) -and $line.Length -le 80 -and $next -and (Test-SongLine $next) -and
                  ($prevBlank -or -not $cur -or $cur.Lines.Count -ge $script:MaxSongs)
        if ($isHead) {
            $cur = @{ Name = $line.TrimEnd(':').Trim(); Category = ''; Lines = New-Object Collections.ArrayList }
            [void]$blocks.Add($cur)
        } else {
            if (-not $cur) { $cur = @{ Name = $DefaultName; Category = ''; Lines = New-Object Collections.ArrayList }; [void]$blocks.Add($cur) }
            [void]$cur.Lines.Add($line)
        }
        $prevBlank = $false
    }
    foreach ($b in $blocks) {
        $numbered = @($b.Lines | Where-Object { $_ -match $script:NumberRx }).Count -ge [Math]::Max(1, [Math]::Ceiling($b.Lines.Count / 2))
        $b.Numbered = $numbered
        $b.Items = @(foreach ($l in $b.Lines) { ConvertFrom-SongLine $l $TitleFirst $numbered })
    }
    return @($blocks | Where-Object { $_.Items.Count -gt 0 })
}

function Read-DocxLines([string]$Path) {
    <# The paragraphs of a Word .docx, one line each (line breaks inside a paragraph make new lines). #>
    $zip = [IO.Compression.ZipFile]::OpenRead($Path)
    try {
        $entry = $zip.GetEntry('word/document.xml')
        if (-not $entry) { throw "This doesn't look like a Word document." }
        $sr = New-Object IO.StreamReader ($entry.Open())
        try { $xml = [xml]$sr.ReadToEnd() } finally { $sr.Dispose() }
    } finally { $zip.Dispose() }
    $ns = New-Object Xml.XmlNamespaceManager $xml.NameTable
    $ns.AddNamespace('w', 'http://schemas.openxmlformats.org/wordprocessingml/2006/main')
    $lines = New-Object Collections.ArrayList
    foreach ($p in $xml.SelectNodes('//w:body//w:p', $ns)) {
        $sb = New-Object Text.StringBuilder
        foreach ($n in $p.SelectNodes('.//w:t | .//w:tab | .//w:br | .//w:cr', $ns)) {
            switch ($n.LocalName) {
                't' { [void]$sb.Append($n.InnerText) }
                'tab' { [void]$sb.Append("`t") }
                default { [void]$lines.Add($sb.ToString()); [void]$sb.Clear() }
            }
        }
        [void]$lines.Add($sb.ToString())
    }
    return @($lines)
}

function Read-CsvBlocks([string]$Path, [string]$DefaultName, [bool]$TitleFirst) {
    $rows = @(Import-Csv -LiteralPath $Path -Encoding UTF8)
    if (-not $rows.Count) { return @() }
    $names = @($rows[0].PSObject.Properties.Name)
    $pick = { param([string]$Rx) $names | Where-Object { $_.Trim() -match $Rx } | Select-Object -First 1 }
    $cTitle = & $pick '^(title|song|song title|track|track title|name)$'
    if (-not $cTitle) {
        # No headings: every line is "artist, title" (or "title, artist").
        $lines = @(Get-Content -LiteralPath $Path -Encoding UTF8 | Where-Object { $_.Trim() } | ForEach-Object {
                $f = @(ConvertFrom-Csv -InputObject $_ -Header 'A', 'B', 'C')[0]
                if ($f.B) { '{0} - {1}{2}' -f $f.A.Trim(), $f.B.Trim(), $(if ($f.C) { ' - ' + $f.C.Trim() } else { '' }) } else { [string]$f.A }
            })
        return @(Split-ImportText $lines $DefaultName $TitleFirst)
    }
    $cArtist = & $pick '^(artist|artists|singer|band|performer|by)$'
    $cNote = & $pick '^(note|notes|comment|comments|why)$'
    $cList = & $pick '^(list|list name|chart|top 10|top ten)$'
    $cCat = & $pick '^(category|group|genre)$'
    $cPos = & $pick '^(no|no\.|number|position|pos|rank|#)$'
    $cPath = & $pick '^(path|file|file path|filename)$'
    $blocks = [ordered]@{}
    foreach ($r in $rows) {
        $title = ([string]$r.$cTitle).Trim()
        if (-not $title) { continue }
        $ln = if ($cList -and ([string]$r.$cList).Trim()) { ([string]$r.$cList).Trim() } else { $DefaultName }
        if (-not $blocks.Contains($ln)) { $blocks[$ln] = @{ Name = $ln; Category = ''; Items = New-Object Collections.ArrayList } }
        $b = $blocks[$ln]
        if ($cCat -and -not $b.Category) { $b.Category = ([string]$r.$cCat).Trim() }
        $pos = 0
        if ($cPos) { [void][int]::TryParse(([string]$r.$cPos).Trim().TrimStart('#'), [ref]$pos) }
        [void]$b.Items.Add(@{ Raw = $null; Title = $title; Artist = $(if ($cArtist) { ([string]$r.$cArtist).Trim() } else { '' })
                Note = $(if ($cNote) { ([string]$r.$cNote).Trim() } else { '' }); Path = $(if ($cPath) { ([string]$r.$cPath).Trim() } else { '' }); Pos = $pos })
    }
    foreach ($b in $blocks.Values) {
        if (@($b.Items | Where-Object { $_.Pos -gt 0 }).Count -eq $b.Items.Count) { $b.Items = @($b.Items | Sort-Object { $_.Pos }) } else { $b.Items = @($b.Items) }
    }
    return @($blocks.Values)
}

function Read-PlaylistBlock([string]$Path, [string]$DefaultName, [bool]$TitleFirst) {
    $dir = Split-Path -Parent $Path
    $enc = if ($Path -like '*.m3u8') { [Text.Encoding]::UTF8 } else { [Text.Encoding]::Default }
    $info = $null
    $items = New-Object Collections.ArrayList
    foreach ($line in [IO.File]::ReadAllLines($Path, $enc)) {
        $l = $line.Trim().TrimStart([char]0xFEFF)
        if (-not $l) { continue }
        if ($l -like '#EXTINF*') { $c = $l.IndexOf(','); $info = if ($c -ge 0) { $l.Substring($c + 1).Trim() } else { $null }; continue }
        if ($l.StartsWith('#')) { continue }
        $p = $l
        if ($p -match '^file:///') { try { $p = ([Uri]$p).LocalPath } catch { Write-Verbose 'not a file URL' } }
        if (-not [IO.Path]::IsPathRooted($p) -and $p -notmatch '^[a-z]+://') { try { $p = [IO.Path]::GetFullPath((Join-Path $dir $p)) } catch { Write-Verbose 'bad path' } }
        if ($info) { $s = ConvertFrom-SongLine $info $TitleFirst $false }
        else {
            $tag = [MyTop10s.Tags]::Read($p)
            if (-not $tag[0]) { $tag = [MyTop10s.Library]::Guess($p) }
            $s = @{ Raw = $null; Title = $tag[0]; Artist = $tag[1]; Note = '' }
        }
        $s.Path = $p
        [void]$items.Add($s)
        $info = $null
    }
    return @(@{ Name = $DefaultName; Category = ''; Items = @($items) })
}

function Read-ImportFile {
    <# A file's lists, as blocks. #>
    param([string]$Path, [bool]$TitleFirst)
    $name = [IO.Path]::GetFileNameWithoutExtension($Path)
    switch -Regex ([IO.Path]::GetExtension($Path).ToLowerInvariant()) {
        '^\.docx$' { return @(Split-ImportText (Read-DocxLines $Path) $name $TitleFirst) }
        '^\.csv$' { return @(Read-CsvBlocks $Path $name $TitleFirst) }
        '^\.m3u8?$' { return @(Read-PlaylistBlock $Path $name $TitleFirst) }
        default {
            $bytes = [IO.File]::ReadAllBytes($Path)
            $text = if ($bytes.Length -ge 2 -and (($bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) -or ($bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF))) { [IO.File]::ReadAllText($Path) }
                    else {
                        try { (New-Object Text.UTF8Encoding $false, $true).GetString($bytes).TrimStart([char]0xFEFF) }
                        catch { [Text.Encoding]::Default.GetString($bytes) }  # deliberate: not UTF-8, so read it as the Windows code page instead
                    }
            return @(Split-ImportText ($text -split "`r?`n") $name $TitleFirst)
        }
    }
}
#endregion IMPORT

#region FORMS
# ---------------------------------------------------------------------------
#  Small windows: a list's name and category, a song, Find my songs,
#  Categories, Import and Settings. Every type-in box has a Clear button.
# ---------------------------------------------------------------------------
function Connect-ClearButton {
    <# A Clear button beside a box: enabled while the box has text; clears it and puts the cursor back. #>
    param([Windows.Controls.TextBox]$Box, [Windows.Controls.Button]$Button)
    $Button.Tag = $Box
    $Box.Tag = $Button
    $Button.IsEnabled = [bool]$Box.Text
    $Button.ToolTip = 'Empty the box'
    $Box.Add_TextChanged({ $this.Tag.IsEnabled = [bool]$this.Text })
    $Button.Add_Click({ $this.Tag.Clear(); [void]$this.Tag.Focus() })
}

function Set-CategoryChips {
    <# Buttons for the categories you have, under a category box: a click puts its name in the box. #>
    param([Windows.Controls.WrapPanel]$Panel, [Windows.Controls.TextBox]$Box)
    $Panel.Children.Clear()
    foreach ($c in $script:Categories) {
        $b = New-Object Windows.Controls.Button
        $b.Content = $c; $b.Tag = $Box
        $b.Style = $Panel.FindResource('Small'); $b.Margin = '0,0,6,6'
        $b.Add_Click({ $this.Tag.Text = [string]$this.Content; [void]$this.Tag.Focus(); $this.Tag.CaretIndex = $this.Tag.Text.Length })
        [void]$Panel.Children.Add($b)
    }
}

$script:ListFormXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="600" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,8,22,16">
    <TextBlock Text="Name of the list" Style="{StaticResource Section}"/>
    <DockPanel>
      <Button x:Name="ClrName" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0"/>
      <TextBox x:Name="TxtName" Height="32"/>
    </DockPanel>
    <TextBlock Text="Such as My top 10 TV themes, Best of the 80s, Sunday chill-out." Foreground="{Soft}" FontSize="12.5" Margin="0,6,0,0"/>
    <TextBlock Text="Category" Style="{StaticResource Section}"/>
    <DockPanel>
      <Button x:Name="ClrCat" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0"/>
      <TextBox x:Name="TxtCat" Height="32"/>
    </DockPanel>
    <TextBlock x:Name="TxtCatHint" Text="Type a new category, or click one you have:" Foreground="{Soft}" FontSize="12.5" Margin="0,8,0,6"/>
    <WrapPanel x:Name="PanelCats"/>
    <DockPanel Margin="0,16,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="BtnOk" Content="OK" Style="{StaticResource Accent}" MinWidth="90" IsDefault="True"/>
        <Button x:Name="BtnCancel" Content="Cancel" MinWidth="90" Margin="0" IsCancel="True"/>
      </StackPanel>
      <TextBlock x:Name="TxtMsg" VerticalAlignment="Center" TextWrapping="Wrap" Foreground="{Bad}" Margin="0,0,12,0"/>
    </DockPanel>
  </StackPanel>
</Window>
'@

function Show-ListForm {
    <# Name and category for a new list or an old one; @{ Name; Category } or $null. #>
    param([string]$Title, [string]$Name, [string]$Category)
    $w = New-XamlWindow $script:ListFormXaml $script:Window
    $w.Title = $Title
    $f = @{}; foreach ($n in 'TxtName', 'ClrName', 'TxtCat', 'ClrCat', 'TxtCatHint', 'PanelCats', 'BtnOk', 'BtnCancel', 'TxtMsg') { $f[$n] = $w.FindName($n) }
    $f.TxtName.Text = $Name; $f.TxtCat.Text = $Category
    Connect-ClearButton $f.TxtName $f.ClrName
    Connect-ClearButton $f.TxtCat $f.ClrCat
    Set-CategoryChips $f.PanelCats $f.TxtCat
    if (-not $script:Categories.Count) { $f.TxtCatHint.Text = 'Type a name for the category, such as TV Themes, 80s or Chill-Out.' }
    $script:FormResult = $null
    $f.BtnCancel.Add_Click({ $w.Close() })
    $f.BtnOk.Add_Click({
            $n = $f.TxtName.Text.Trim(); $c = $f.TxtCat.Text.Trim()
            if (-not $n) { $f.TxtMsg.Text = 'Give the list a name.'; [void]$f.TxtName.Focus(); return }
            if (-not $c) { $f.TxtMsg.Text = 'Give it a category (or click one).'; [void]$f.TxtCat.Focus(); return }
            $script:FormResult = @{ Name = $n; Category = $c }
            $w.Close()
        })
    $w.Add_ContentRendered({ [void]$f.TxtName.Focus(); $f.TxtName.SelectAll() })
    [void]$w.ShowDialog()
    return $script:FormResult
}

$script:SongFormXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="760" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,8,22,16">
    <TextBlock Text="Song title" Style="{StaticResource Section}"/>
    <DockPanel>
      <Button x:Name="ClrTitle" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0"/>
      <TextBox x:Name="TxtTitle" Height="32"/>
    </DockPanel>
    <DockPanel Margin="0,18,0,6">
      <Button x:Name="BtnSwap" DockPanel.Dock="Right" Content="Swap title and artist" Style="{StaticResource Small}" Margin="0" ToolTip="For a song typed the wrong way round"/>
      <TextBlock Text="Artist" FontSize="13" FontWeight="SemiBold" Foreground="{Accent}" VerticalAlignment="Bottom"/>
    </DockPanel>
    <DockPanel>
      <Button x:Name="ClrArtist" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0"/>
      <TextBox x:Name="TxtArtist" Height="32"/>
    </DockPanel>
    <TextBlock Text="Music file" Style="{StaticResource Section}"/>
    <DockPanel>
      <Button x:Name="BtnFind" DockPanel.Dock="Right" Content="Find in my music..." Style="{StaticResource SmallAccent}" Margin="6,0,0,0" ToolTip="Look for it in your music folder"/>
      <Button x:Name="BtnBrowse" DockPanel.Dock="Right" Content="Browse..." Style="{StaticResource Small}" Margin="6,0,0,0" ToolTip="Pick a file anywhere"/>
      <Button x:Name="ClrPath" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0"/>
      <TextBox x:Name="TxtPath" Height="32"/>
    </DockPanel>
    <TextBlock x:Name="TxtPathInfo" Foreground="{Soft}" FontSize="12.5" TextWrapping="Wrap" Margin="0,6,0,0"/>
    <TextBlock Text="Note (if you like)" Style="{StaticResource Section}"/>
    <DockPanel>
      <Button x:Name="ClrNote" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0" VerticalAlignment="Top"/>
      <TextBox x:Name="TxtNote" Height="64" TextWrapping="Wrap" VerticalContentAlignment="Top" Padding="8,6" MaxLength="300"/>
    </DockPanel>
    <TextBlock Text="Why it's in your top 10, where you first heard it ..." Foreground="{Soft}" FontSize="12.5" Margin="0,6,0,0"/>
    <DockPanel Margin="0,18,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="BtnOk" Content="OK" Style="{StaticResource Accent}" MinWidth="90" IsDefault="True"/>
        <Button x:Name="BtnCancel" Content="Cancel" MinWidth="90" Margin="0" IsCancel="True"/>
      </StackPanel>
      <TextBlock x:Name="TxtMsg" VerticalAlignment="Center" TextWrapping="Wrap" Foreground="{Bad}" Margin="0,0,12,0"/>
    </DockPanel>
  </StackPanel>
</Window>
'@

function Show-SongForm {
    <# A song's title, artist, file and note. Changes the song given, or returns a new one; $null on Cancel. #>
    param([MyTop10s.Song]$Song, [string]$Title = 'Song')
    $w = New-XamlWindow $script:SongFormXaml $script:Window
    $w.Title = $Title
    $f = @{}
    foreach ($n in 'TxtTitle', 'ClrTitle', 'TxtArtist', 'ClrArtist', 'BtnSwap', 'TxtPath', 'ClrPath', 'BtnBrowse', 'BtnFind', 'TxtPathInfo', 'TxtNote', 'ClrNote', 'BtnOk', 'BtnCancel', 'TxtMsg') { $f[$n] = $w.FindName($n) }
    if ($Song) { $f.TxtTitle.Text = $Song.Title; $f.TxtArtist.Text = $Song.Artist; $f.TxtPath.Text = $Song.Path; $f.TxtNote.Text = $Song.Note }
    Connect-ClearButton $f.TxtTitle $f.ClrTitle
    Connect-ClearButton $f.TxtArtist $f.ClrArtist
    Connect-ClearButton $f.TxtPath $f.ClrPath
    Connect-ClearButton $f.TxtNote $f.ClrNote
    $pathInfo = {
        $p = $f.TxtPath.Text.Trim().Trim('"')
        if (-not $p) { $f.TxtPathInfo.Foreground = Get-Brush 'Soft'; $f.TxtPathInfo.Text = 'No file yet. You can add one later: the song is listed as No file linked until you do.'; return }
        if (Test-Path -LiteralPath $p -PathType Leaf) { $f.TxtPathInfo.Foreground = Get-Brush 'Good'; $f.TxtPathInfo.Text = 'Found.' }
        else { $f.TxtPathInfo.Foreground = Get-Brush 'Warn'; $f.TxtPathInfo.Text = "That file can't be found. Check the drive is connected, or pick it again." }
    }
    & $pathInfo
    $f.TxtPath.Add_TextChanged({ & $pathInfo })
    $useFile = {
        param([string]$Path, [string]$T, [string]$A)
        $f.TxtPath.Text = $Path
        if (-not $T) {
            $tag = [MyTop10s.Tags]::Read($Path)
            if (-not $tag[0]) { $tag = [MyTop10s.Library]::Guess($Path) }
            $T = $tag[0]; $A = $tag[1]
        }
        if (-not $f.TxtTitle.Text.Trim()) { $f.TxtTitle.Text = $T }
        if (-not $f.TxtArtist.Text.Trim()) { $f.TxtArtist.Text = $A }
    }
    $f.BtnSwap.Add_Click({ $t = $f.TxtTitle.Text; $f.TxtTitle.Text = $f.TxtArtist.Text; $f.TxtArtist.Text = $t })
    $f.BtnBrowse.Add_Click({
            $dlg = New-Object Microsoft.Win32.OpenFileDialog
            $dlg.Title = 'Pick the music file'
            $dlg.Filter = 'Music files|*.mp3;*.m4a;*.flac;*.wav;*.wma;*.aac|All files|*.*'
            $cur = $f.TxtPath.Text.Trim().Trim('"')
            $dir = if ($cur) { Split-Path -Parent $cur } else { Get-MusicFolder }
            if ($dir -and (Test-Path -LiteralPath $dir -PathType Container)) { $dlg.InitialDirectory = $dir }
            if ($dlg.ShowDialog($w)) { & $useFile $dlg.FileName '' '' }
        })
    $f.BtnFind.Add_Click({
            $q = ('{0} {1}' -f $f.TxtArtist.Text.Trim(), $f.TxtTitle.Text.Trim()).Trim()
            $hit = Show-FindForm -Query $q -Owner $w
            if ($hit) { & $useFile $hit.Path $hit.Title $hit.Artist }
        })
    $script:FormResult = $null
    $f.BtnCancel.Add_Click({ $w.Close() })
    $f.BtnOk.Add_Click({
            if (-not $f.TxtTitle.Text.Trim()) { $f.TxtMsg.Text = 'Give the song a title.'; [void]$f.TxtTitle.Focus(); return }
            $p = $f.TxtPath.Text.Trim().Trim('"')
            if ($p -and -not [IO.Path]::IsPathRooted($p)) { $f.TxtMsg.Text = 'The music file needs its whole path, such as M:\Music\Song.mp3.'; return }
            $s = if ($Song) { $Song } else { New-Object MyTop10s.Song }
            $s.Title = $f.TxtTitle.Text; $s.Artist = $f.TxtArtist.Text; $s.Path = $p; $s.Note = ($f.TxtNote.Text -replace '\s*\r?\n\s*', ' ')
            $s.Check()
            $script:FormResult = $s
            $w.Close()
        })
    $w.Add_ContentRendered({ [void]$f.TxtTitle.Focus(); $f.TxtTitle.SelectAll() })
    [void]$w.ShowDialog()
    return $script:FormResult
}

$script:FindFormXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="900" Height="700" MinWidth="640" MinHeight="460" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="22,16,22,16">
    <DockPanel DockPanel.Dock="Top">
      <Button x:Name="ClrFind" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0"/>
      <Grid>
        <TextBox x:Name="TxtFind" Height="36" FontSize="15"/>
        <TextBlock x:Name="TxtFindHint" Text="Type words from the title or the artist" Foreground="{Soft}" Margin="11,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
      </Grid>
    </DockPanel>
    <DockPanel DockPanel.Dock="Top" Margin="0,8,0,8">
      <Button x:Name="BtnReread" DockPanel.Dock="Right" Content="Read my music again" Style="{StaticResource Small}" Margin="6,0,0,0" ToolTip="Read the music folder afresh (after you've added music)"/>
      <TextBlock x:Name="TxtFindInfo" Foreground="{Soft}" FontSize="12.5" TextWrapping="Wrap" VerticalAlignment="Center"/>
    </DockPanel>
    <DockPanel DockPanel.Dock="Bottom" Margin="0,12,0,0">
      <Button x:Name="BtnBrowse" DockPanel.Dock="Left" Content="Browse for a file..." Style="{StaticResource Small}"/>
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="BtnUse" Content="Use this file" Style="{StaticResource Accent}" MinWidth="110" IsDefault="True" IsEnabled="False"/>
        <Button x:Name="BtnCancel" Content="Cancel" MinWidth="90" Margin="0" IsCancel="True"/>
      </StackPanel>
      <TextBlock/>
    </DockPanel>
    <Border Style="{StaticResource Card}" Background="{Field}" Padding="6">
      <ListBox x:Name="LstHits" Background="Transparent" BorderThickness="0" ScrollViewer.HorizontalScrollBarVisibility="Disabled"
               VirtualizingPanel.IsVirtualizing="True" VirtualizingPanel.VirtualizationMode="Recycling">
        <ListBox.ItemTemplate><DataTemplate>
          <StackPanel ToolTip="{Binding Path}">
            <TextBlock Text="{Binding Title}" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
            <TextBlock Foreground="{Soft}" FontSize="12.5" TextTrimming="CharacterEllipsis"><Run Text="{Binding ArtistLine, Mode=OneWay}"/><Run Text="   in "/><Run Text="{Binding Folder, Mode=OneWay}"/></TextBlock>
          </StackPanel>
        </DataTemplate></ListBox.ItemTemplate>
      </ListBox>
    </Border>
  </DockPanel>
</Window>
'@

function Show-FindForm {
    <# Find my songs: search the music index; @{ Path; Title; Artist } or $null. #>
    param([string]$Query, [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:FindFormXaml $Owner
    $w.Title = 'Find in my music'
    $f = @{}; foreach ($n in 'TxtFind', 'ClrFind', 'TxtFindHint', 'BtnReread', 'TxtFindInfo', 'BtnBrowse', 'BtnUse', 'BtnCancel', 'LstHits') { $f[$n] = $w.FindName($n) }
    Connect-ClearButton $f.TxtFind $f.ClrFind
    $script:FindForm = $f
    $run = {
        $q = $f.TxtFind.Text
        $f.TxtFindHint.Visibility = if ($q) { 'Collapsed' } else { 'Visible' }
        $all = $script:Tracks
        if (-not (Get-MusicFolder)) { $f.TxtFindInfo.Foreground = Get-Brush 'Warn'; $f.TxtFindInfo.Text = "No music folder yet: pick it in Settings, then My Top 10s can find your songs. Or click Browse for a file."; $f.LstHits.ItemsSource = $null; return }
        $busy = $script:IndexJob -and -not $script:IndexJob.Done
        if (-not $all -or -not $all.Count) {
            $f.TxtFindInfo.Foreground = Get-Brush 'Soft'
            $f.TxtFindInfo.Text = if ($busy) { 'Reading your music for the first time: {0:N0} songs so far. The results show here as soon as it has finished.' -f $script:IndexJob.Found } else { 'No songs found in your music folder yet. Click Read my music again.' }
            $f.LstHits.ItemsSource = $null; return
        }
        $hits = [MyTop10s.Library]::Search($all, $q, 300)
        $f.LstHits.ItemsSource = $hits
        if ($hits.Count) { $f.LstHits.SelectedIndex = 0 }
        $f.TxtFindInfo.Foreground = Get-Brush 'Soft'
        $f.TxtFindInfo.Text = if (-not $q.Trim()) { '{0:N0} songs in your music folder. Type to find one.' -f $all.Count }
                              elseif (-not $hits.Count) { 'Nothing matches. Try fewer words, or just a word from the title.' }
                              else { '{0} of {1:N0} songs match{2}' -f $(if ($hits.Count -ge 300) { 'The first 300' } else { '{0:N0}' -f $hits.Count }), $all.Count, $(if ($busy) { ' (still reading your music)' } else { '' }) }
    }
    $f.Run = $run
    $debounce = New-Object Windows.Threading.DispatcherTimer
    $debounce.Interval = [TimeSpan]::FromMilliseconds(180)
    $debounce.Add_Tick({ $this.Stop(); & $run })
    $f.TxtFind.Add_TextChanged({ $debounce.Stop(); $debounce.Start() })
    $f.TxtFind.Add_PreviewKeyDown({
            param($s, $e)
            if ($e.Key -eq 'Escape' -and $s.Text) { $s.Clear(); $e.Handled = $true }
            elseif ($e.Key -eq 'Down' -and $f.LstHits.Items.Count) { $f.LstHits.SelectedIndex = [Math]::Min($f.LstHits.Items.Count - 1, $f.LstHits.SelectedIndex + 1); $f.LstHits.ScrollIntoView($f.LstHits.SelectedItem); $e.Handled = $true }
            elseif ($e.Key -eq 'Up' -and $f.LstHits.Items.Count) { $f.LstHits.SelectedIndex = [Math]::Max(0, $f.LstHits.SelectedIndex - 1); $f.LstHits.ScrollIntoView($f.LstHits.SelectedItem); $e.Handled = $true }
        })
    $f.LstHits.Add_SelectionChanged({ $f.BtnUse.IsEnabled = [bool]$f.LstHits.SelectedItem })
    $script:FormResult = $null
    $pick = { $t = $f.LstHits.SelectedItem; if ($t) { $script:FormResult = @{ Path = $t.Path; Title = $t.Title; Artist = $t.Artist }; $w.Close() } }
    $f.BtnUse.Add_Click($pick)
    $f.LstHits.Add_MouseDoubleClick($pick)
    $f.BtnCancel.Add_Click({ $w.Close() })
    $f.BtnBrowse.Add_Click({
            $dlg = New-Object Microsoft.Win32.OpenFileDialog
            $dlg.Title = 'Pick the music file'
            $dlg.Filter = 'Music files|*.mp3;*.m4a;*.flac;*.wav;*.wma;*.aac|All files|*.*'
            $m = Get-MusicFolder
            if ($m -and (Test-Path -LiteralPath $m -PathType Container)) { $dlg.InitialDirectory = $m }
            if ($dlg.ShowDialog($w)) { $script:FormResult = @{ Path = $dlg.FileName; Title = ''; Artist = '' }; $w.Close() }
        })
    $f.BtnReread.Add_Click({ if (Start-MusicIndex) { & $run } else { & $run } })
    $w.Add_Closed({ $script:FindForm = $null; $debounce.Stop() })
    $f.TxtFind.Text = $Query
    & $run
    $w.Add_ContentRendered({ [void]$f.TxtFind.Focus(); $f.TxtFind.CaretIndex = $f.TxtFind.Text.Length })
    [void]$w.ShowDialog()
    return $script:FormResult
}

$script:CategoriesXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="560" Height="560" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="22,16,22,16">
    <TextBlock DockPanel.Dock="Top" Text="Your categories group your lists on the left. Pick one to rename or remove it." TextWrapping="Wrap" Foreground="{Soft}" FontSize="12.5" Margin="0,0,0,10"/>
    <DockPanel DockPanel.Dock="Bottom" Margin="0,14,0,0">
      <Button x:Name="BtnClose" DockPanel.Dock="Right" Content="Close" MinWidth="90" Margin="0" IsCancel="True"/>
      <TextBlock x:Name="TxtMsg" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,0,12,0"/>
    </DockPanel>
    <StackPanel DockPanel.Dock="Bottom" Margin="0,12,0,0">
      <DockPanel>
        <Button x:Name="ClrName" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0"/>
        <TextBox x:Name="TxtName" Height="32"/>
      </DockPanel>
      <StackPanel Orientation="Horizontal" Margin="0,10,0,0">
        <Button x:Name="BtnAdd" Content="Add" Style="{StaticResource SmallAccent}" ToolTip="Add the name in the box as a new category"/>
        <Button x:Name="BtnRename" Content="Rename" Style="{StaticResource Small}" ToolTip="Give the chosen category the name in the box; its lists move with it"/>
        <Button x:Name="BtnRemove" Content="Remove" Style="{StaticResource Small}" ToolTip="Remove the chosen category; its lists move to Other"/>
      </StackPanel>
    </StackPanel>
    <Border Style="{StaticResource Card}" Background="{Field}" Padding="6">
      <ListBox x:Name="LstCats" Background="Transparent" BorderThickness="0"/>
    </Border>
  </DockPanel>
</Window>
'@

function Get-ListsIn([string]$Category) { return @($script:Lists | Where-Object { $_.Category -eq $Category }) }

function Show-CategoriesForm {
    $w = New-XamlWindow $script:CategoriesXaml $script:Window
    $w.Title = 'Categories'
    $f = @{}; foreach ($n in 'LstCats', 'TxtName', 'ClrName', 'BtnAdd', 'BtnRename', 'BtnRemove', 'BtnClose', 'TxtMsg') { $f[$n] = $w.FindName($n) }
    Connect-ClearButton $f.TxtName $f.ClrName
    $say = { param([string]$Text, [string]$Tone = 'Good') $f.TxtMsg.Foreground = Get-Brush $Tone; $f.TxtMsg.Text = $Text }
    $fill = {
        param([string]$Select)
        $f.LstCats.Items.Clear()
        foreach ($c in $script:Categories) {
            $n = (Get-ListsIn $c).Count
            $item = New-Object Windows.Controls.ListBoxItem
            $item.Tag = $c
            $item.Content = '{0}   {1} {2}' -f $c, $script:Dot, (Get-Plural $n 'list' 'lists')
            [void]$f.LstCats.Items.Add($item)
            if ($c -eq $Select) { $f.LstCats.SelectedItem = $item }
        }
        $f.BtnRename.IsEnabled = $f.BtnRemove.IsEnabled = [bool]$f.LstCats.SelectedItem
    }
    & $fill ''
    $f.LstCats.Add_SelectionChanged({
            $it = $f.LstCats.SelectedItem
            $f.BtnRename.IsEnabled = $f.BtnRemove.IsEnabled = [bool]$it
            if ($it) { $f.TxtName.Text = [string]$it.Tag }
        })
    $f.BtnAdd.Add_Click({
            $n = $f.TxtName.Text.Trim()
            if (-not $n) { & $say 'Type the new category''s name in the box.' 'Bad'; return }
            if ($script:Categories -contains $n) { & $say "You already have $n." 'Warn'; return }
            Add-Category $n; Save-TopLists; & $fill $n; & $say "Added $n."
        })
    $f.BtnRename.Add_Click({
            $it = $f.LstCats.SelectedItem; if (-not $it) { return }
            $old = [string]$it.Tag; $n = $f.TxtName.Text.Trim()
            if (-not $n) { & $say 'Type the new name in the box.' 'Bad'; return }
            if ($n -ceq $old) { & $say 'Type a different name in the box first.' 'Warn'; return }
            foreach ($l in (Get-ListsIn $old)) { $l.Category = $n }
            [void]$script:Categories.Remove($old)
            if ($script:Categories -notcontains $n) { Add-Category $n }
            Save-TopLists; Update-ListView; & $fill $n; & $say "Renamed $old to $n."
        })
    $f.BtnRemove.Add_Click({
            $it = $f.LstCats.SelectedItem; if (-not $it) { return }
            $old = [string]$it.Tag
            $in = Get-ListsIn $old
            if ($in.Count) {
                if (-not (Show-AppMessage ("Remove the category $old?`n`nIts {0} move to Other. No list is deleted." -f (Get-Plural $in.Count 'list' 'lists')) -Title 'Remove category' -YesText 'Remove' -NoText 'Cancel' -Owner $w)) { return }
                foreach ($l in $in) { $l.Category = 'Other' }
                Add-Category 'Other'
            }
            [void]$script:Categories.Remove($old)
            Save-TopLists; Update-ListView; & $fill ''; $f.TxtName.Clear(); & $say "Removed $old."
        })
    $f.BtnClose.Add_Click({ $w.Close() })
    [void]$w.ShowDialog()
}

$script:ImportXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1000" Height="780" MinWidth="820" MinHeight="600" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="22,12,22,16">
    <TextBlock x:Name="TxtFile" DockPanel.Dock="Top" Foreground="{Soft}" FontSize="12.5" TextTrimming="CharacterEllipsis"/>
    <DockPanel DockPanel.Dock="Bottom" Margin="0,16,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="BtnImport" Content="Import" Style="{StaticResource Accent}" MinWidth="110" IsDefault="True"/>
        <Button x:Name="BtnCancel" Content="Cancel" MinWidth="90" Margin="0" IsCancel="True"/>
      </StackPanel>
      <TextBlock x:Name="TxtMsg" VerticalAlignment="Center" TextWrapping="Wrap" Foreground="{Bad}" Margin="0,0,12,0"/>
    </DockPanel>
    <StackPanel DockPanel.Dock="Bottom">
      <TextBlock Text="Lines are written" Style="{StaticResource Section}"/>
      <StackPanel Orientation="Horizontal">
        <RadioButton x:Name="RbArtistFirst" Content="Artist - Title" GroupName="Order" Margin="0,0,24,0" IsChecked="True"/>
        <RadioButton x:Name="RbTitleFirst" Content="Title - Artist" GroupName="Order" Margin="0"/>
      </StackPanel>
      <TextBlock Text="Category for these lists" Style="{StaticResource Section}"/>
      <DockPanel>
        <Button x:Name="ClrCat" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0"/>
        <TextBox x:Name="TxtCat" Height="32"/>
      </DockPanel>
      <WrapPanel x:Name="PanelCats" Margin="0,8,0,0"/>
      <TextBlock x:Name="TxtCatInfo" Foreground="{Soft}" FontSize="12.5" TextWrapping="Wrap" Margin="0,2,0,0"/>
      <CheckBox x:Name="ChkLink" Content="Link the songs to files in my music folder" Margin="0,14,0,0"/>
    </StackPanel>
    <Grid Margin="0,10,0,0">
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="14"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
      <DockPanel Grid.Column="0">
        <TextBlock DockPanel.Dock="Top" Text="Lists found (untick any you don't want)" FontWeight="SemiBold" Foreground="{Accent}" Margin="0,0,0,6"/>
        <Border Style="{StaticResource Card}" Background="{Field}" Padding="6"><ListBox x:Name="LstBlocks" Background="Transparent" BorderThickness="0" ScrollViewer.HorizontalScrollBarVisibility="Disabled"/></Border>
      </DockPanel>
      <DockPanel Grid.Column="2">
        <TextBlock DockPanel.Dock="Top" Text="Songs in the chosen list" FontWeight="SemiBold" Foreground="{Accent}" Margin="0,0,0,6"/>
        <Border Style="{StaticResource Card}" Background="{Field}" Padding="12,8">
          <ScrollViewer VerticalScrollBarVisibility="Auto"><TextBlock x:Name="TxtPreview" TextWrapping="Wrap" LineHeight="22"/></ScrollViewer>
        </Border>
      </DockPanel>
    </Grid>
  </DockPanel>
</Window>
'@

function Update-ImportBlock {
    <# Reads the lines of a block again, for the "Artist - Title" or "Title - Artist" choice. #>
    param([hashtable]$Block, [bool]$TitleFirst)
    $Block.Items = @(foreach ($it in $Block.Items) {
            if ($null -eq $it.Raw) { $it; continue }
            $n = ConvertFrom-SongLine $it.Raw $TitleFirst ([bool]$Block.Numbered)
            $n.Path = $it.Path
            $n
        })
}

function Show-ImportForm {
    <# Import lists from a .txt, .docx, .csv or .m3u/.m3u8 file. Returns the lists added. #>
    param([string]$Path)
    if (-not $Path) {
        $dlg = New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Title = 'Import lists'
        $dlg.Filter = 'Lists (*.txt, *.docx, *.csv, *.m3u, *.m3u8)|*.txt;*.docx;*.csv;*.m3u;*.m3u8|Text files|*.txt|Word documents|*.docx|Spreadsheets saved as CSV|*.csv|Playlists|*.m3u;*.m3u8|All files|*.*'
        $dlg.InitialDirectory = [Environment]::GetFolderPath('MyDocuments')
        if (-not $dlg.ShowDialog($script:Window)) { return 0 }
        $Path = $dlg.FileName
    }
    try { $blocks = @(Read-ImportFile $Path $false) }
    catch {
        Write-AppLog "Import of $Path failed: $($_.Exception.Message)"
        [void](Show-AppMessage "That file couldn't be read:`n`n$($_.Exception.Message)" -Title 'Import lists'); return 0
    }
    if (-not $blocks.Count) { [void](Show-AppMessage "No songs were found in $([IO.Path]::GetFileName($Path)).`n`nPut one song per line, such as: Artist - Title" -Title 'Import lists'); return 0 }

    $w = New-XamlWindow $script:ImportXaml $script:Window
    $w.Title = 'Import lists'
    $f = @{}
    foreach ($n in 'TxtFile', 'LstBlocks', 'TxtPreview', 'RbArtistFirst', 'RbTitleFirst', 'TxtCat', 'ClrCat', 'PanelCats', 'TxtCatInfo', 'ChkLink', 'BtnImport', 'BtnCancel', 'TxtMsg') { $f[$n] = $w.FindName($n) }
    $f.TxtFile.Text = "From $Path"
    $f.TxtFile.ToolTip = $Path
    Connect-ClearButton $f.TxtCat $f.ClrCat
    Set-CategoryChips $f.PanelCats $f.TxtCat
    $f.TxtCat.Text = if ($script:Current) { $script:Current.Category } else { '' }
    $own = @($blocks | Where-Object { $_.Category }).Count
    $f.TxtCatInfo.Text = if ($own) { 'Lists with their own category in the file keep it.' } else { 'Type a new category, or click one you have.' }
    $haveIndex = [bool]($script:Tracks -and $script:Tracks.Count)
    $f.ChkLink.IsChecked = $haveIndex
    $f.ChkLink.IsEnabled = $haveIndex
    if (-not $haveIndex) { $f.ChkLink.Content = 'Link the songs to files in my music folder (pick your music folder in Settings first)' }

    $preview = {
        $it = $f.LstBlocks.SelectedItem
        if (-not $it) { $f.TxtPreview.Text = ''; return }
        $b = $it.Tag
        $lines = New-Object Collections.ArrayList
        $i = 0
        foreach ($s in $b.Items) {
            $i++
            if ($i -eq $script:MaxSongs + 1) { [void]$lines.Add("`nNot kept (a list holds $script:MaxSongs songs):") }
            [void]$lines.Add(('{0}.  {1}{2}{3}' -f $i, $s.Title, $(if ($s.Artist) { "  $([char]0x2014)  $($s.Artist)" } else { '' }), $(if ($s.Path) { '   (file linked)' } else { '' })))
        }
        $f.TxtPreview.Text = $lines -join "`n"
    }
    $fill = {
        $sel = [Math]::Max(0, $f.LstBlocks.SelectedIndex)
        $checked = @{}
        foreach ($c in $f.LstBlocks.Items) { $checked[$c.Tag] = [bool]$c.Content.IsChecked }
        $f.LstBlocks.Items.Clear()
        foreach ($b in $blocks) {
            $n = $b.Items.Count
            $cb = New-Object Windows.Controls.CheckBox
            $cb.IsChecked = if ($checked.ContainsKey($b)) { $checked[$b] } else { $true }
            $cb.Content = '{0}   {1} {2}{3}' -f $b.Name, $script:Dot, (Get-Plural $n 'song' 'songs'), $(if ($n -gt $script:MaxSongs) { " (the first $script:MaxSongs are kept)" } else { '' })
            $item = New-Object Windows.Controls.ListBoxItem
            $item.Content = $cb; $item.Tag = $b
            [void]$f.LstBlocks.Items.Add($item)
        }
        if ($f.LstBlocks.Items.Count) { $f.LstBlocks.SelectedIndex = [Math]::Min($sel, $f.LstBlocks.Items.Count - 1) }
        & $preview
    }
    & $fill
    $f.LstBlocks.Add_SelectionChanged({ & $preview })
    $reorder = { foreach ($b in $blocks) { Update-ImportBlock $b ([bool]$f.RbTitleFirst.IsChecked) }; & $fill }
    $f.RbArtistFirst.Add_Checked($reorder)
    $f.RbTitleFirst.Add_Checked($reorder)
    $script:ImportCount = 0
    $f.BtnCancel.Add_Click({ $w.Close() })
    $f.BtnImport.Add_Click({
            Invoke-Safely {
                $pickedBlocks = @($f.LstBlocks.Items | Where-Object { $_.Content.IsChecked } | ForEach-Object { $_.Tag })
                if (-not $pickedBlocks.Count) { $f.TxtMsg.Text = 'Tick at least one list.'; return }
                $cat = $f.TxtCat.Text.Trim()
                if (-not $cat -and @($pickedBlocks | Where-Object { -not $_.Category }).Count) { $f.TxtMsg.Text = 'Give these lists a category (or click one).'; [void]$f.TxtCat.Focus(); return }
                $link = [bool]$f.ChkLink.IsChecked
                $linked = 0; $last = $null
                foreach ($b in $pickedBlocks) {
                    $t = New-Object MyTop10s.TopList
                    $t.Name = $b.Name
                    $t.Category = if ($b.Category) { $b.Category } else { $cat }
                    foreach ($s in @($b.Items | Select-Object -First $script:MaxSongs)) {
                        $song = New-SongItem $s.Title $s.Artist $s.Path $s.Note
                        if ($link -and $song.State -ne 'ok') {
                            $hit = [MyTop10s.Library]::Best($script:Tracks, $song.Title, $song.Artist)
                            if ($hit) { $song.Path = $hit.Path; $song.Check(); $linked++ }
                        }
                        $t.Songs.Add($song)
                    }
                    $t.Renumber()
                    Add-Category $t.Category
                    $script:Lists.Add($t)
                    $last = $t
                }
                Save-TopLists
                $script:ImportCount = $pickedBlocks.Count
                $script:ImportLast = $last
                $script:ImportLinked = $linked
                $w.Close()
            }
        })
    [void]$w.ShowDialog()
    if ($script:ImportCount) {
        Update-ListView
        Show-TopList $script:ImportLast
        $msg = 'Imported {0} from {1}.' -f (Get-Plural $script:ImportCount 'list' 'lists'), [IO.Path]::GetFileName($Path)
        if ($script:ImportLinked) { $msg += ' {0} linked to your music.' -f (Get-Plural $script:ImportLinked 'song was' 'songs were') }
        Set-Status $msg 'Good'
    }
    return $script:ImportCount
}

$script:SettingsXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="780" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,8,22,16">
    <TextBlock Text="Your music folder" Style="{StaticResource Section}"/>
    <DockPanel>
      <Button x:Name="StMusicOpen" DockPanel.Dock="Right" Content="Open" Style="{StaticResource Small}" Margin="6,0,0,0" ToolTip="Show the folder in File Explorer"/>
      <Button x:Name="StMusicBrowse" DockPanel.Dock="Right" Content="Browse" Style="{StaticResource Small}" Margin="6,0,0,0" ToolTip="Pick the folder"/>
      <Button x:Name="StMusicClear" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0"/>
      <TextBox x:Name="StMusic" Height="32"/>
    </DockPanel>
    <TextBlock x:Name="StMusicInfo" Foreground="{Soft}" FontSize="12.5" TextWrapping="Wrap" Margin="0,6,0,0"/>
    <TextBlock Text="Find my songs" Style="{StaticResource Section}"/>
    <DockPanel>
      <Button x:Name="StReread" DockPanel.Dock="Right" Content="Read my music again" Style="{StaticResource Small}" Margin="6,0,0,0" ToolTip="Read the music folder afresh (after you've added music)"/>
      <TextBlock x:Name="StIndexInfo" TextWrapping="Wrap" VerticalAlignment="Center" FontSize="12.5" Foreground="{Soft}"/>
    </DockPanel>
    <CheckBox x:Name="StAutoLink" Content="Link missing songs to files in my music folder by themselves" Margin="0,12,0,0"
              ToolTip="When a song has no file, or its file has gone, and your music has the same title by the same artist"/>
    <TextBlock Text="Look" Style="{StaticResource Section}"/>
    <StackPanel Orientation="Horizontal">
      <RadioButton x:Name="StLight" Content="Light" GroupName="Look" Margin="0,4,22,0"/>
      <RadioButton x:Name="StDark" Content="Dark" GroupName="Look" Margin="0,4,22,0"/>
      <RadioButton x:Name="StSystem" Content="The same as Windows" GroupName="Look" Margin="0,4,0,0"/>
    </StackPanel>
    <TextBlock Text="The look is used the next time the app starts." Foreground="{Soft}" FontSize="12" Margin="0,10,0,0"/>
    <DockPanel Margin="0,20,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="BtnSave" Content="Save" Style="{StaticResource Accent}" MinWidth="90" IsDefault="True"/>
        <Button x:Name="BtnCancel" Content="Cancel" MinWidth="90" Margin="0" IsCancel="True"/>
      </StackPanel>
      <TextBlock x:Name="StMessage" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,0,12,0"/>
    </DockPanel>
  </StackPanel>
</Window>
'@

function Get-IndexInfo {
    $m = Get-MusicFolder
    if (-not $m) { return 'Pick your music folder first.' }
    if ($script:IndexJob -and -not $script:IndexJob.Done) { return ('Reading your music: {0:N0} songs so far...' -f $script:IndexJob.Found) }
    $n = if ($script:Tracks) { $script:Tracks.Count } else { 0 }
    $when = ''
    if (Test-Path -LiteralPath $script:IndexPath) { $when = ', read ' + (Get-Item -LiteralPath $script:IndexPath).LastWriteTime.ToString('d MMM yyyy HH:mm') }
    return ('{0} found in your music folder{1}.' -f (Get-Plural $n 'song' 'songs'), $when)
}

function Show-Settings {
    $w = New-XamlWindow $script:SettingsXaml $script:Window
    $w.Title = 'Settings'
    $f = @{}
    foreach ($n in 'StMusic', 'StMusicInfo', 'StMusicOpen', 'StMusicBrowse', 'StMusicClear', 'StReread', 'StIndexInfo', 'StAutoLink',
                   'StLight', 'StDark', 'StSystem', 'StMessage', 'BtnSave', 'BtnCancel') { $f[$n] = $w.FindName($n) }
    $f.StMusic.Text = [string]$script:Settings.MusicFolder
    Connect-ClearButton $f.StMusic $f.StMusicClear
    $f.StAutoLink.IsChecked = [bool]$script:Settings.AutoLink
    switch ($script:Settings.Look) { 'Dark' { $f.StDark.IsChecked = $true } 'Light' { $f.StLight.IsChecked = $true } default { $f.StSystem.IsChecked = $true } }
    $say = { param([string]$Text, [string]$Tone = 'Good') $f.StMessage.Foreground = Get-Brush $Tone; $f.StMessage.Text = $Text }
    $musicInfo = {
        $t = $f.StMusic.Text.Trim()
        if (-not $t) { $f.StMusicInfo.Foreground = Get-Brush 'Soft'; $f.StMusicInfo.Text = 'Empty, so Find my songs has nothing to look in. You can still pick each file with Browse.'; return }
        $full = [Environment]::ExpandEnvironmentVariables($t)
        if (-not [IO.Path]::IsPathRooted($full)) { $f.StMusicInfo.Foreground = Get-Brush 'Bad'; $f.StMusicInfo.Text = 'Give the whole path, such as M:\Music.'; return }
        if (Test-Path -LiteralPath $full -PathType Container) { $f.StMusicInfo.Foreground = Get-Brush 'Soft'; $f.StMusicInfo.Text = 'Songs in this folder and every folder inside it can be found and linked.' }
        else { $f.StMusicInfo.Foreground = Get-Brush 'Warn'; $f.StMusicInfo.Text = "That folder can't be found." }
    }
    & $musicInfo
    $f.StIndexInfo.Text = Get-IndexInfo
    $script:SettingsInfo = $f.StIndexInfo
    $f.StMusic.Add_TextChanged({ & $musicInfo; $f.StMessage.Text = '' })
    $f.StMusicBrowse.Add_Click({
            $dlg = New-Object HomeTools.FolderDialog
            $dlg.Description = 'Pick your music folder'
            $cur = $f.StMusic.Text.Trim()
            $dlg.SelectedPath = if ($cur) { [Environment]::ExpandEnvironmentVariables($cur) } else { [Environment]::GetFolderPath('MyMusic') }
            if ($dlg.ShowDialog($w) -eq 'OK' -and $dlg.SelectedPath) { $f.StMusic.Text = $dlg.SelectedPath }
        })
    $f.StMusicOpen.Add_Click({
            $p = [Environment]::ExpandEnvironmentVariables($f.StMusic.Text.Trim())
            if ($p -and (Test-Path -LiteralPath $p -PathType Container)) { Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$p`"" }
            else { & $say "That folder can't be found." 'Warn' }
        })
    $f.StReread.Add_Click({
            if (($f.StMusic.Text.Trim()) -ne [string]$script:Settings.MusicFolder) { & $say 'Save the new music folder first.' 'Warn'; return }
            if (Start-MusicIndex) { & $say 'Reading your music in the background.' }
            $f.StIndexInfo.Text = Get-IndexInfo
        })
    foreach ($c in $f.StLight, $f.StDark, $f.StSystem, $f.StAutoLink) { $c.Add_Click({ $f.StMessage.Text = '' }) }
    $f.BtnCancel.Add_Click({ $w.Close() })
    $f.BtnSave.Add_Click({
            Invoke-Safely {
                $m = $f.StMusic.Text.Trim()
                if ($m -and -not [IO.Path]::IsPathRooted([Environment]::ExpandEnvironmentVariables($m))) { & $say 'The music folder needs a whole path, such as M:\Music.' 'Bad'; return }
                $oldMusic = Get-MusicFolder
                $script:Settings.MusicFolder = $m
                $script:Settings.AutoLink = [bool]$f.StAutoLink.IsChecked
                $script:Settings.Look = if ($f.StDark.IsChecked) { 'Dark' } elseif ($f.StLight.IsChecked) { 'Light' } else { 'System' }
                Save-AppSetting
                $msg = 'Saved.'
                if ((Get-MusicFolder) -ne $oldMusic) {
                    $script:Tracks = $null
                    if (Get-MusicFolder) { [void](Start-MusicIndex); $msg += ' Reading your music in the background.' }
                }
                if ($script:Settings.Look -ne $script:StartLook) { $msg += ' The new look is used the next time the app starts.' }
                $f.StIndexInfo.Text = Get-IndexInfo
                & $say $msg
                $f.BtnCancel.Content = 'Close'
            }
        })
    $w.Add_Closed({ $script:SettingsInfo = $null })
    [void]$w.ShowDialog()
}
#endregion FORMS


#region SCREEN
# ---------------------------------------------------------------------------
#  Main window: your lists on the left (grouped by category), the chosen list
#  on the right numbered 1 to 10, and the player underneath it.
# ---------------------------------------------------------------------------
$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1600" Height="1080" MinWidth="1180" MinHeight="760" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" FontSize="14" Background="{Page}" Foreground="{Ink}">
  <Window.Resources>
STYLES
    <Style x:Key="ListItem" TargetType="ListBoxItem">
      <Setter Property="Cursor" Value="Hand"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" BorderBrush="Transparent" BorderThickness="3,0,0,0" CornerRadius="6" Padding="10,7" Margin="0,0,0,2"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/><Setter TargetName="B" Property="BorderBrush" Value="{Fill}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="SongItem" TargetType="ListBoxItem">
      <Setter Property="Cursor" Value="Hand"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" BorderBrush="{Line}" BorderThickness="0,0,0,1" Padding="10,6,12,6"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="IconText" TargetType="TextBlock">
      <Setter Property="FontFamily" Value="Segoe MDL2 Assets"/><Setter Property="FontSize" Value="13"/><Setter Property="VerticalAlignment" Value="Center"/><Setter Property="Margin" Value="0,1,8,0"/>
    </Style>
  </Window.Resources>
  <DockPanel>
    <!-- Top: name, Import and New list -->
    <Border DockPanel.Dock="Top" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,0,0,1" Padding="18,12">
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnImport" ToolTip="Read lists you already have: .txt, Word .docx, .csv or .m3u/.m3u8">
            <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE8E5;" Style="{StaticResource IconText}"/><TextBlock Text="Import lists..."/></StackPanel>
          </Button>
          <Button x:Name="BtnNewList" Style="{StaticResource Accent}" Margin="0" ToolTip="Make a new top 10 list">
            <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE710;" Style="{StaticResource IconText}"/><TextBlock Text="New list"/></StackPanel>
          </Button>
        </StackPanel>
        <StackPanel Orientation="Horizontal">
          <Image x:Name="ImgLogo" Width="38" Height="38" Margin="0,0,12,0" RenderOptions.BitmapScalingMode="HighQuality"/>
          <StackPanel VerticalAlignment="Center">
            <TextBlock Text="My Top 10s" FontSize="20" FontWeight="SemiBold"/>
            <TextBlock Text="Your top ten songs for anything, linked to your music" Foreground="{Soft}" FontSize="12"/>
          </StackPanel>
        </StackPanel>
      </DockPanel>
    </Border>

    <!-- Bottom: counts, messages and buttons -->
    <Border DockPanel.Dock="Bottom" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="18,8">
      <DockPanel VerticalAlignment="Center">
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnSettings" Content="Settings" Style="{StaticResource Small}"/>
          <Button x:Name="BtnHelp" Content="Help" Style="{StaticResource Small}" ToolTip="F1"/>
          <Button x:Name="BtnAbout" Content="About" Style="{StaticResource Small}" Margin="0"/>
        </StackPanel>
        <TextBlock x:Name="TxtCounts" DockPanel.Dock="Left" VerticalAlignment="Center" Margin="0,0,18,0"/>
        <TextBlock x:Name="TxtStatus" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Foreground="{Soft}" Margin="0,0,16,0"/>
      </DockPanel>
    </Border>

    <Grid Margin="16">
      <Grid.ColumnDefinitions><ColumnDefinition Width="400"/><ColumnDefinition Width="16"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>

      <!-- Left: your lists -->
      <Border Grid.Column="0" Style="{StaticResource Card}" Padding="12">
        <DockPanel>
          <DockPanel DockPanel.Dock="Top" Margin="2,0,0,8">
            <Button x:Name="BtnCategories" DockPanel.Dock="Right" Content="Categories..." Style="{StaticResource Small}" Margin="0" ToolTip="Add, rename or remove categories"/>
            <TextBlock Text="Your lists" FontSize="16" FontWeight="SemiBold" VerticalAlignment="Center"/>
          </DockPanel>
          <DockPanel DockPanel.Dock="Top" Margin="0,0,0,6">
            <Button x:Name="BtnClearSearch" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0" IsEnabled="False" ToolTip="Empty the search box (Esc)"/>
            <Grid>
              <TextBox x:Name="TxtSearch" Height="34"/>
              <TextBlock x:Name="TxtSearchHint" Text="Find a list or a song" Foreground="{Soft}" Margin="11,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
            </Grid>
          </DockPanel>
          <Grid>
            <ListBox x:Name="LstLists" Background="Transparent" BorderThickness="0" ItemContainerStyle="{StaticResource ListItem}" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
              <ListBox.GroupStyle>
                <GroupStyle>
                  <GroupStyle.HeaderTemplate><DataTemplate>
                    <TextBlock Margin="6,12,0,4" FontSize="12.5" FontWeight="SemiBold" Foreground="{Accent}"><Run Text="{Binding Name, Mode=OneWay}"/><Run Text="  "/><Run Text="{Binding ItemCount, Mode=OneWay}" Foreground="{Soft}"/></TextBlock>
                  </DataTemplate></GroupStyle.HeaderTemplate>
                </GroupStyle>
              </ListBox.GroupStyle>
              <ListBox.ContextMenu>
                <ContextMenu>
                  <MenuItem x:Name="MnuListPlay" Header="Play"/>
                  <MenuItem x:Name="MnuListCountdown" Header="Countdown (10 to 1)"/>
                  <Separator/>
                  <MenuItem x:Name="MnuListEdit" Header="Rename / change category..."/>
                  <MenuItem x:Name="MnuListDelete" Header="Delete list..."/>
                </ContextMenu>
              </ListBox.ContextMenu>
              <ListBox.ItemTemplate><DataTemplate>
                <StackPanel>
                  <TextBlock Text="{Binding Name}" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                  <TextBlock Text="{Binding Info}" Foreground="{Soft}" FontSize="12" TextTrimming="CharacterEllipsis"/>
                </StackPanel>
              </DataTemplate></ListBox.ItemTemplate>
            </ListBox>
            <TextBlock x:Name="TxtNoMatch" Text="No list or song matches." Foreground="{Soft}" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
            <StackPanel x:Name="PanelNoLists" VerticalAlignment="Center" Margin="18,0" Visibility="Collapsed">
              <TextBlock Text="&#xE8D6;" FontFamily="Segoe MDL2 Assets" FontSize="36" Foreground="{Accent}" HorizontalAlignment="Center"/>
              <TextBlock Text="No lists yet." FontSize="16" FontWeight="SemiBold" HorizontalAlignment="Center" Margin="0,12,0,0"/>
              <TextBlock Text="Make your first top 10, or bring in lists you already have." TextWrapping="Wrap" TextAlignment="Center" Foreground="{Soft}" Margin="0,6,0,16"/>
              <Button x:Name="BtnFirstList" Content="New list" Style="{StaticResource Accent}" HorizontalAlignment="Center" Margin="0,0,0,8"/>
              <Button x:Name="BtnFirstImport" Content="Import lists..." HorizontalAlignment="Center" Margin="0"/>
            </StackPanel>
          </Grid>
        </DockPanel>
      </Border>

      <!-- Right: the chosen list -->
      <Border Grid.Column="2" Style="{StaticResource Card}" Padding="20,16">
        <Grid>
          <DockPanel x:Name="PanelList">
            <!-- Name of the list -->
            <DockPanel DockPanel.Dock="Top" Margin="0,0,0,12">
              <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Top">
                <Button x:Name="BtnEditList" Content="Rename / category" Style="{StaticResource Small}" ToolTip="Change the list's name or category"/>
                <Button x:Name="BtnDeleteList" Content="Delete list" Style="{StaticResource Small}" Margin="0" ToolTip="Delete this list (asks first; your music files are never touched)"/>
              </StackPanel>
              <StackPanel>
                <TextBlock x:Name="TxtListCat" Foreground="{Accent}" FontWeight="SemiBold" FontSize="13"/>
                <TextBlock x:Name="TxtListName" FontSize="26" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                <TextBlock x:Name="TxtListInfo" Foreground="{Soft}"/>
              </StackPanel>
            </DockPanel>
            <!-- What you can do with it -->
            <WrapPanel DockPanel.Dock="Top" Margin="0,0,0,10">
              <Button x:Name="BtnAddSong" Style="{StaticResource Accent}" Margin="0,0,8,6" ToolTip="Add a song to this list">
                <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE710;" Style="{StaticResource IconText}"/><TextBlock Text="Add song"/></StackPanel>
              </Button>
              <Button x:Name="BtnPlay" Margin="0,0,8,6" ToolTip="Play the list from number 1 to number 10">
                <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE768;" Style="{StaticResource IconText}"/><TextBlock Text="Play"/></StackPanel>
              </Button>
              <Button x:Name="BtnCountdown" Margin="0,0,8,6" ToolTip="Play it like a chart show: number 10 first, number 1 last">
                <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE74A;" Style="{StaticResource IconText}"/><TextBlock Text="Countdown 10 to 1"/></StackPanel>
              </Button>
              <Button x:Name="BtnPlaylist" Margin="0,0,8,6" ToolTip="Save the list as an .m3u8 or .m3u playlist">
                <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE90B;" Style="{StaticResource IconText}"/><TextBlock Text="Make playlist"/><TextBlock Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" FontSize="9" VerticalAlignment="Center" Margin="8,2,0,0"/></StackPanel>
                <Button.ContextMenu>
                  <ContextMenu>
                    <MenuItem x:Name="MnuPlaylistTop" Header="Number 1 first..."/>
                    <MenuItem x:Name="MnuPlaylistCountdown" Header="Countdown (10 to 1)..."/>
                  </ContextMenu>
                </Button.ContextMenu>
              </Button>
              <Button x:Name="BtnPicture" Margin="0,0,8,6" ToolTip="Save the list as a PNG picture to share">
                <StackPanel Orientation="Horizontal"><TextBlock Text="&#xEB9F;" Style="{StaticResource IconText}"/><TextBlock Text="Save as picture"/></StackPanel>
              </Button>
              <Button x:Name="BtnPrint" Margin="0,0,8,6" ToolTip="Print the list">
                <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE749;" Style="{StaticResource IconText}"/><TextBlock Text="Print"/></StackPanel>
              </Button>
            </WrapPanel>

            <!-- The player -->
            <Border DockPanel.Dock="Bottom" Background="{Band}" CornerRadius="10" Padding="14,10" Margin="0,12,0,0">
              <DockPanel>
                <Border x:Name="BoxNowNumber" DockPanel.Dock="Left" Width="54" Height="54" CornerRadius="27" Background="{Fill}" Margin="0,0,14,0" VerticalAlignment="Center">
                  <TextBlock x:Name="TxtNowNumber" Text="&#xE8D6;" FontFamily="Segoe UI" FontSize="24" FontWeight="Bold" Foreground="{AccentInk}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                </Border>
                <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center" Margin="12,0,0,0">
                  <StackPanel Orientation="Horizontal" VerticalAlignment="Center" Margin="0,0,18,0" ToolTip="Volume">
                    <Button x:Name="BtnMute" Style="{StaticResource Round}" Content="&#xE767;" Width="34" Height="34" FontSize="14" Margin="0,0,4,0" ToolTip="Sound off / on"/>
                    <Slider x:Name="SldVolume" Width="130" Minimum="0" Maximum="100" VerticalAlignment="Center"/>
                    <TextBlock x:Name="TxtVolume" Width="40" Margin="8,0,0,0" Foreground="{Soft}" FontSize="12.5" VerticalAlignment="Center"/>
                  </StackPanel>
                  <Button x:Name="BtnPrev" Style="{StaticResource Round}" Content="&#xE892;" ToolTip="Previous song"/>
                  <Button x:Name="BtnPlayPause" Style="{StaticResource BigRound}" Content="&#xE768;" ToolTip="Play / pause (Space)"/>
                  <Button x:Name="BtnStop" Style="{StaticResource Round}" Content="&#xE71A;" ToolTip="Stop"/>
                  <Button x:Name="BtnNext" Style="{StaticResource Round}" Content="&#xE893;" ToolTip="Next song"/>
                </StackPanel>
                <StackPanel VerticalAlignment="Center">
                  <TextBlock x:Name="TxtNowTitle" Text="Nothing playing" FontSize="15" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                  <TextBlock x:Name="TxtNowInfo" Text="Click Play, Countdown, or the play button beside a song." Foreground="{Soft}" FontSize="12.5" TextTrimming="CharacterEllipsis"/>
                  <DockPanel Margin="0,4,0,0">
                    <TextBlock x:Name="TxtTime" DockPanel.Dock="Right" Foreground="{Soft}" FontSize="12.5" Margin="10,0,0,0" VerticalAlignment="Center" FontFamily="Consolas, Segoe UI"/>
                    <Slider x:Name="SldPos" Minimum="0" Maximum="1" IsEnabled="False"/>
                  </DockPanel>
                </StackPanel>
              </DockPanel>
            </Border>

            <!-- Buttons for the chosen song -->
            <DockPanel DockPanel.Dock="Bottom" Margin="0,10,0,0">
              <TextBlock DockPanel.Dock="Right" Text="Drag a song to move it" Foreground="{Soft}" FontSize="12.5" VerticalAlignment="Center"/>
              <StackPanel Orientation="Horizontal">
                <Button x:Name="BtnUp" Style="{StaticResource Small}" ToolTip="Move the chosen song up (Ctrl+Up)">
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE70E;" Style="{StaticResource IconText}" FontSize="11"/><TextBlock Text="Move up"/></StackPanel>
                </Button>
                <Button x:Name="BtnDown" Style="{StaticResource Small}" ToolTip="Move the chosen song down (Ctrl+Down)">
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE70D;" Style="{StaticResource IconText}" FontSize="11"/><TextBlock Text="Move down"/></StackPanel>
                </Button>
                <Button x:Name="BtnEditSong" Content="Edit..." Style="{StaticResource Small}" ToolTip="Change the title, artist, file or note (or double-click the song)"/>
                <Button x:Name="BtnFindSong" Content="Find file..." Style="{StaticResource Small}" ToolTip="Find the song in your music folder"/>
                <Button x:Name="BtnRemoveSong" Content="Remove" Style="{StaticResource Small}" ToolTip="Take the song off this list (asks first; the file is never touched)"/>
              </StackPanel>
            </DockPanel>

            <!-- The songs -->
            <Grid>
              <ListBox x:Name="LstSongs" Background="Transparent" BorderThickness="0" ItemContainerStyle="{StaticResource SongItem}" AllowDrop="True"
                       ScrollViewer.HorizontalScrollBarVisibility="Disabled">
                <ListBox.ContextMenu>
                  <ContextMenu>
                    <MenuItem x:Name="MnuSongPlay" Header="Play"/>
                    <MenuItem x:Name="MnuSongEdit" Header="Edit..."/>
                    <MenuItem x:Name="MnuSongFind" Header="Find file in my music..."/>
                    <MenuItem x:Name="MnuSongFolder" Header="Show in folder"/>
                    <Separator/>
                    <MenuItem x:Name="MnuSongUp" Header="Move up"/>
                    <MenuItem x:Name="MnuSongDown" Header="Move down"/>
                    <Separator/>
                    <MenuItem x:Name="MnuSongRemove" Header="Remove from this list..."/>
                  </ContextMenu>
                </ListBox.ContextMenu>
                <ListBox.ItemTemplate><DataTemplate>
                  <DockPanel>
                    <Border DockPanel.Dock="Left" Width="42" Height="42" CornerRadius="21" Background="{Fill}" Margin="0,0,12,0" VerticalAlignment="Center">
                      <TextBlock Text="{Binding Number}" Foreground="{AccentInk}" FontSize="19" FontWeight="Bold" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                    </Border>
                    <Button DockPanel.Dock="Left" Uid="Play" Style="{StaticResource Round}" Content="{Binding PlayGlyph}" ToolTip="{Binding PlayTip}" IsEnabled="{Binding CanPlay}" Margin="0,0,12,0" VerticalAlignment="Center"/>
                    <Border x:Name="Badge" DockPanel.Dock="Right" CornerRadius="4" Padding="8,3" VerticalAlignment="Center" Margin="10,0,0,0" Visibility="{Binding StateVisibility}" Background="{Soft}" ToolTip="{Binding PathTip}">
                      <TextBlock Text="{Binding StateText}" Foreground="{Card}" FontSize="12" FontWeight="SemiBold"/>
                    </Border>
                    <StackPanel VerticalAlignment="Center" ToolTip="{Binding PathTip}">
                      <TextBlock Text="{Binding Title}" FontSize="16" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                      <TextBlock Text="{Binding ArtistLine}" Foreground="{Soft}" TextTrimming="CharacterEllipsis"/>
                      <TextBlock Text="{Binding Note}" Visibility="{Binding NoteVisibility}" FontStyle="Italic" Foreground="{Soft}" FontSize="12.5" TextWrapping="Wrap" Margin="0,2,0,0"/>
                    </StackPanel>
                  </DockPanel>
                  <DataTemplate.Triggers>
                    <DataTrigger Binding="{Binding State}" Value="missing"><Setter TargetName="Badge" Property="Background" Value="{Bad}"/></DataTrigger>
                  </DataTemplate.Triggers>
                </DataTemplate></ListBox.ItemTemplate>
              </ListBox>
              <StackPanel x:Name="PanelNoSongs" VerticalAlignment="Center" HorizontalAlignment="Center" Visibility="Collapsed">
                <TextBlock Text="No songs in this list yet." FontSize="16" FontWeight="SemiBold" HorizontalAlignment="Center"/>
                <TextBlock Text="Click Add song to put in your number 1 (you can move songs about later)." Foreground="{Soft}" HorizontalAlignment="Center" Margin="0,6,0,0"/>
              </StackPanel>
            </Grid>
          </DockPanel>
          <StackPanel x:Name="PanelNoList" VerticalAlignment="Center" HorizontalAlignment="Center" Visibility="Collapsed">
            <Image x:Name="ImgBig" Width="96" Height="96" Opacity="0.9" RenderOptions.BitmapScalingMode="HighQuality"/>
            <TextBlock x:Name="TxtNoList" Text="Pick a list on the left." FontSize="17" FontWeight="SemiBold" HorizontalAlignment="Center" Margin="0,14,0,0"/>
            <TextBlock Text="Each list holds your ten favourite songs, linked to your music files." Foreground="{Soft}" HorizontalAlignment="Center" Margin="0,6,0,0"/>
          </StackPanel>
        </Grid>
      </Border>
    </Grid>
  </DockPanel>
</Window>
'@

function Set-Status([string]$Text, [string]$Tone = 'Soft') {
    $ui = $script:UI
    if (-not $ui) { return }
    $ui.TxtStatus.Text = $Text
    $ui.TxtStatus.Foreground = Get-Brush $Tone
    $ui.TxtStatus.ToolTip = $Text
}

function Invoke-Safely([scriptblock]$Action) {
    try { & $Action }
    catch {
        Write-AppLog "Error: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"
        [void](Show-AppMessage "Something went wrong:`n`n$($_.Exception.Message)")
    }
}

function Update-Counts {
    <# The status bar: "3 lists in 2 categories  ·  2 songs not found". #>
    $ui = $script:UI
    $cats = @($script:Lists | ForEach-Object { $_.Category } | Sort-Object -Unique).Count
    $missing = 0
    foreach ($l in $script:Lists) { $missing += $l.Missing }
    $ui.TxtCounts.Inlines.Clear()
    $ui.TxtCounts.Inlines.Add((New-Object Windows.Documents.Run ('{0} in {1}' -f (Get-Plural $script:Lists.Count 'list' 'lists'), (Get-Plural $cats 'category' 'categories'))))
    if ($missing) {
        $ui.TxtCounts.Inlines.Add((New-Object Windows.Documents.Run "  $script:Dot  "))
        $r = New-Object Windows.Documents.Run (Get-Plural $missing 'song not found' 'songs not found')
        $r.Foreground = Get-Brush 'Warn'; $r.FontWeight = 'SemiBold'
        $ui.TxtCounts.Inlines.Add($r)
    }
    $ui.PanelNoLists.Visibility = if ($script:Lists.Count) { 'Collapsed' } else { 'Visible' }
    $ui.TxtNoMatch.Visibility = if ($script:Lists.Count -and $script:ListView.IsEmpty) { 'Visible' } else { 'Collapsed' }
}

function Test-ListMatch($List) {
    $q = $script:UI.TxtSearch.Text.Trim()
    if (-not $q) { return $true }
    $n = [MyTop10s.Library]::Norm($q)
    if (-not $n) { return $true }
    $hay = [MyTop10s.Library]::Norm($List.Name + ' ' + $List.Category)
    foreach ($s in $List.Songs) { $hay += ' ' + [MyTop10s.Library]::Norm($s.Title + ' ' + $s.Artist) }
    foreach ($w in $n.Split(' ')) { if ($hay.IndexOf($w) -lt 0) { return $false } }
    return $true
}

function Update-ListView {
    <# Sorts and filters the lists again (after a rename, a new list or a search). #>
    $script:ListView.Refresh()
    if ($script:Current -and $script:UI.LstLists.SelectedItem -ne $script:Current) {
        $script:Selecting = $true
        $script:UI.LstLists.SelectedItem = $script:Current
        $script:Selecting = $false
    }
    Update-Counts
}

function Update-ListHeader {
    $ui = $script:UI; $l = $script:Current
    if (-not $l) { return }
    $l.Renumber()
    $ui.TxtListCat.Text = $l.Category.ToUpper()
    $ui.TxtListName.Text = $l.Name
    $left = $script:MaxSongs - $l.Songs.Count
    $ui.TxtListInfo.Text = $l.Info + $(if ($left -gt 0 -and $l.Songs.Count) { "  $script:Dot  room for $left more" } elseif (-not $left) { "  $script:Dot  full" } else { '' })
    $ui.PanelNoSongs.Visibility = if ($l.Songs.Count) { 'Collapsed' } else { 'Visible' }
    $playable = @($l.Songs | Where-Object { $_.CanPlay }).Count
    $ui.BtnAddSong.IsEnabled = $l.Songs.Count -lt $script:MaxSongs
    $ui.BtnAddSong.ToolTip = if ($ui.BtnAddSong.IsEnabled) { 'Add a song to this list' } else { 'The list is full: remove a song to make room' }
    foreach ($b in $ui.BtnPlay, $ui.BtnCountdown, $ui.BtnPlaylist) { $b.IsEnabled = $playable -gt 0 }
    foreach ($b in $ui.BtnPicture, $ui.BtnPrint) { $b.IsEnabled = $l.Songs.Count -gt 0 }
    Update-SongButtons
    Update-Counts
    if (-not $script:Queue) { Update-PlayerButtons }
}

function Update-SongButtons {
    $ui = $script:UI
    $s = $ui.LstSongs.SelectedItem
    $i = $ui.LstSongs.SelectedIndex
    $n = if ($script:Current) { $script:Current.Songs.Count } else { 0 }
    $ui.BtnUp.IsEnabled = $s -and $i -gt 0
    $ui.BtnDown.IsEnabled = $s -and $i -lt $n - 1
    foreach ($b in $ui.BtnEditSong, $ui.BtnFindSong, $ui.BtnRemoveSong) { $b.IsEnabled = [bool]$s }
}

function Show-TopList($List) {
    <# Opens a list on the right. #>
    $ui = $script:UI
    $script:Current = $List
    if (-not $List) {
        $ui.PanelList.Visibility = 'Collapsed'; $ui.PanelNoList.Visibility = 'Visible'
        $ui.TxtNoList.Text = if ($script:Lists.Count) { 'Pick a list on the left.' } else { 'Make your first list with New list.' }
        $ui.LstSongs.ItemsSource = $null
        return
    }
    foreach ($s in $List.Songs) { $s.Check() }
    $ui.PanelList.Visibility = 'Visible'; $ui.PanelNoList.Visibility = 'Collapsed'
    $ui.LstSongs.ItemsSource = $List.Songs
    if ($ui.LstLists.SelectedItem -ne $List) { $script:Selecting = $true; $ui.LstLists.SelectedItem = $List; $script:Selecting = $false }
    $ui.LstLists.ScrollIntoView($List)
    $script:Settings.LastList = $List.Id
    Update-ListHeader
}

function New-TopList {
    $cat = if ($script:Current) { $script:Current.Category } else { '' }
    $r = Show-ListForm -Title 'New list' -Name '' -Category $cat
    if (-not $r) { return }
    $t = New-Object MyTop10s.TopList
    $t.Name = $r.Name; $t.Category = $r.Category
    Add-Category $t.Category
    $script:Lists.Add($t)
    Save-TopLists
    Update-ListView
    Show-TopList $t
    Set-Status "Made $($t.Name). Click Add song to put in your number 1." 'Good'
}

function Edit-TopList($List = $script:Current) {
    if (-not $List) { return }
    $r = Show-ListForm -Title 'Rename / change category' -Name $List.Name -Category $List.Category
    if (-not $r) { return }
    $List.Name = $r.Name; $List.Category = $r.Category
    Add-Category $List.Category
    Save-TopLists
    Update-ListView
    if ($List -eq $script:Current) { Update-ListHeader }
    Set-Status "Saved $($List.Name)." 'Good'
}

function Remove-TopList($List = $script:Current) {
    if (-not $List) { return }
    $ask = "Delete the list $($List.Name)?`n`nIts $(Get-Plural $List.Songs.Count 'song' 'songs') come off the list; your music files are never touched. (The lists as they were before are kept in lists.previous.json.)"
    if (-not (Show-AppMessage $ask -Title 'Delete list' -YesText 'Delete' -NoText 'Cancel')) { return }
    if ($script:Queue -and $script:QueueList -eq $List) { Stop-Player }
    [void]$script:Lists.Remove($List)
    Save-TopLists
    if ($script:Current -eq $List) { Show-TopList $null }
    Update-ListView
    Set-Status "Deleted $($List.Name)."
}

function Add-SongToList {
    $l = $script:Current
    if (-not $l) { return }
    if ($l.Songs.Count -ge $script:MaxSongs) { [void](Show-AppMessage "This list already has $script:MaxSongs songs. Remove one to make room."); return }
    $s = Show-SongForm -Title ('Add song (number {0})' -f ($l.Songs.Count + 1))
    if (-not $s) { return }
    $l.Songs.Add($s)
    Save-TopLists
    Update-ListHeader
    $script:UI.LstSongs.SelectedItem = $s
    $script:UI.LstSongs.ScrollIntoView($s)
    Set-Status ('Added {0} at number {1}.' -f $s.Title, $s.Number) 'Good'
}

function Edit-Song($Song = $script:UI.LstSongs.SelectedItem) {
    if (-not $Song) { return }
    $s = Show-SongForm -Song $Song -Title ('Number {0}' -f $Song.Number)
    if (-not $s) { return }
    Save-TopLists
    Update-ListHeader
    Update-ListView
}

function Find-SongFile($Song = $script:UI.LstSongs.SelectedItem) {
    if (-not $Song) { return }
    $hit = Show-FindForm -Query (('{0} {1}' -f $Song.Artist, $Song.Title).Trim())
    if (-not $hit) { return }
    $Song.Path = $hit.Path
    $Song.Check()
    Save-TopLists
    Update-ListHeader
    Set-Status "Linked $($Song.Title) to $([IO.Path]::GetFileName($hit.Path))." 'Good'
}

function Remove-Song($Song = $script:UI.LstSongs.SelectedItem) {
    if (-not $Song -or -not $script:Current) { return }
    if (-not (Show-AppMessage "Take number $($Song.Number), $($Song.Title), off this list?`n`nThe music file is never touched." -Title 'Remove song' -YesText 'Remove' -NoText 'Cancel')) { return }
    if ($Song.Playing) { Stop-Player }
    [void]$script:Current.Songs.Remove($Song)
    Save-TopLists
    Update-ListHeader
    Set-Status "Removed $($Song.Title)."
}

function Move-Song([int]$From, [int]$To) {
    $l = $script:Current
    if (-not $l -or $From -lt 0 -or $From -ge $l.Songs.Count) { return }
    $To = [Math]::Max(0, [Math]::Min($l.Songs.Count - 1, $To))
    if ($From -eq $To) { return }
    $s = $l.Songs[$From]
    $l.Songs.Move($From, $To)
    Save-TopLists
    Update-ListHeader
    $script:UI.LstSongs.SelectedItem = $s
    $script:UI.LstSongs.ScrollIntoView($s)
    Set-Status ('{0} is now number {1}.' -f $s.Title, ($To + 1))
}

function Show-SongInFolder($Song = $script:UI.LstSongs.SelectedItem) {
    if (-not $Song) { return }
    if ($Song.CanPlay) { Start-Process -FilePath 'explorer.exe' -ArgumentList "/select,`"$($Song.Path)`"" }
    else { Set-Status "$($Song.Title) has no file to show." 'Warn' }
}

function Get-ItemFromSource($Source) {
    <# The ListBoxItem a click or drop landed on. #>
    $o = $Source
    while ($o -and -not ($o -is [Windows.Controls.ListBoxItem])) {
        if ($o -is [Windows.Media.Visual] -or $o -is [Windows.Media.Media3D.Visual3D]) { $o = [Windows.Media.VisualTreeHelper]::GetParent($o) }
        else { $o = [Windows.LogicalTreeHelper]::GetParent($o) }
    }
    return $o
}

function Test-InButton($Source) {
    $o = $Source
    while ($o -and -not ($o -is [Windows.Controls.ListBoxItem])) {
        if ($o -is [Windows.Controls.Primitives.ButtonBase]) { return $true }
        if ($o -is [Windows.Media.Visual]) { $o = [Windows.Media.VisualTreeHelper]::GetParent($o) } else { $o = [Windows.LogicalTreeHelper]::GetParent($o) }
    }
    return $false
}
#endregion SCREEN

#region MUSIC
# ---------------------------------------------------------------------------
#  The music index (Find my songs) and linking missing songs by themselves.
# ---------------------------------------------------------------------------
function Start-MusicIndex {
    <# Reads the music folder in the background; $true if it started. #>
    $m = Get-MusicFolder
    if (-not $m) { Set-Status 'Pick your music folder in Settings first.' 'Warn'; return $false }
    if (-not (Test-Path -LiteralPath $m -PathType Container)) { Set-Status "Your music folder ($m) can't be found. Is the drive connected?" 'Warn'; return $false }
    if ($script:IndexJob -and -not $script:IndexJob.Done) { return $true }
    $script:IndexJob = [MyTop10s.Library]::Start($m, $script:IndexPath)
    $script:IndexTimer.Start()
    Set-Status 'Reading your music in the background...'
    return $true
}

function Complete-MusicIndex {
    $job = $script:IndexJob
    if ($job.Root -ne (Get-MusicFolder)) { return }   # the folder changed while it was reading
    if ($job.Error -and -not $job.Result) { Set-Status "Your music couldn't be read: $($job.Error)" 'Bad'; Write-AppLog "Index: $($job.Error)"; return }
    $script:Tracks = $job.Result
    if ($job.Error) { Write-AppLog "Index: $($job.Error)" }
    Write-AppLog "Index: $($script:Tracks.Count) songs in $($job.Root)"
    $linked = if ($script:Settings.AutoLink) { Repair-MissingSong } else { 0 }
    $msg = 'Your music has been read: {0}.' -f (Get-Plural $script:Tracks.Count 'song' 'songs')
    if ($linked) { $msg += ' {0} linked by themselves.' -f (Get-Plural $linked 'missing song was' 'missing songs were') }
    Set-Status $msg 'Good'
    if ($script:FindForm) { & $script:FindForm.Run }
    if ($script:SettingsInfo) { $script:SettingsInfo.Text = Get-IndexInfo }
}

function Repair-MissingSong {
    <# Links songs with no file, or a file that has gone, to a clear match in the music index. Returns how many. #>
    if (-not $script:Tracks -or -not $script:Tracks.Count) { return 0 }
    $n = 0
    foreach ($l in $script:Lists) {
        foreach ($s in $l.Songs) {
            if ($s.State -eq 'ok' -or -not $s.Title) { continue }
            $hit = [MyTop10s.Library]::Best($script:Tracks, $s.Title, $s.Artist)
            if (-not $hit) { continue }
            $s.Path = $hit.Path; $s.Check()
            if ($s.State -eq 'ok') { $n++ }
        }
        $l.Renumber()
    }
    if ($n) {
        Save-TopLists
        if ($script:Current) { Update-ListHeader }
        Update-ListView
    }
    return $n
}
#endregion MUSIC

#region PLAYER
# ---------------------------------------------------------------------------
#  Playing: one song, the list from 1 to 10, or a countdown from 10 to 1.
#  Windows' own MediaPlayer plays them (MP3, M4A, WMA, WAV, FLAC, AAC).
# ---------------------------------------------------------------------------
$script:Player = New-Object Windows.Media.MediaPlayer
$script:Queue = $null
$script:QueuePos = -1
$script:QueueMode = ''
$script:Paused = $false

function Start-Queue {
    param([string]$Mode, [MyTop10s.Song]$Song)
    $l = $script:Current
    if (-not $l) { return }
    $songs = switch ($Mode) {
        'One' { @($Song) }
        'Countdown' { $a = @($l.Songs | Where-Object { $_.CanPlay }); [array]::Reverse($a); $a }
        default { @($l.Songs | Where-Object { $_.CanPlay }) }
    }
    $songs = @($songs | Where-Object { $_ -and $_.CanPlay })
    if (-not $songs.Count) { Set-Status 'Nothing to play: no song in this list has a file linked yet.' 'Warn'; return }
    Stop-Player
    $script:Queue = $songs
    $script:QueueList = $l
    $script:QueueMode = $Mode
    Start-QueueItem 0
}

function Start-QueueItem([int]$Pos) {
    $ui = $script:UI
    foreach ($s in $script:Queue) { $s.Playing = $false }
    while ($Pos -ge 0 -and $Pos -lt $script:Queue.Count -and -not (Test-Path -LiteralPath $script:Queue[$Pos].Path -PathType Leaf)) {
        $script:Queue[$Pos].Check(); $Pos++
    }
    if ($Pos -lt 0 -or $Pos -ge $script:Queue.Count) { Stop-Player; Set-Status $(if ($script:QueueMode -eq 'Countdown') { 'That was your number 1. The countdown has finished.' } else { 'Finished playing.' }); return }
    $script:QueuePos = $Pos
    $s = $script:Queue[$Pos]
    $script:Player.Open((New-Object Uri ([IO.Path]::GetFullPath($s.Path))))
    $script:Player.Volume = $ui.SldVolume.Value / 100
    $script:Player.Play()
    $script:Paused = $false
    $s.Playing = $true
    $ui.TxtNowNumber.Text = [string]$s.Number
    $ui.TxtNowNumber.FontFamily = 'Segoe UI'
    $ui.TxtNowTitle.Text = $s.Title + $(if ($s.Artist) { "  $([char]0x2014)  $($s.Artist)" } else { '' })
    $what = switch ($script:QueueMode) { 'Countdown' { "Countdown: number $($s.Number) of $($script:QueueList.Songs.Count)" } 'One' { "Number $($s.Number) in $($script:QueueList.Name)" } default { "Playing $($script:QueueList.Name): number $($s.Number)" } }
    $ui.TxtNowInfo.Text = $what + $(if ($script:Queue.Count -gt 1) { "  $script:Dot  song $($Pos + 1) of $($script:Queue.Count)" } else { '' })
    $ui.SldPos.IsEnabled = $true
    Update-PlayerButtons
    if ($script:QueueList -eq $script:Current) { $ui.LstSongs.ScrollIntoView($s) }
}

function Stop-Player {
    $ui = $script:UI
    try { $script:Player.Stop(); $script:Player.Close() } catch { Write-Verbose 'player' }
    if ($script:Queue) { foreach ($s in $script:Queue) { $s.Playing = $false } }
    $script:Queue = $null; $script:QueuePos = -1; $script:Paused = $false
    if ($ui) {
        $ui.TxtNowNumber.Text = [string][char]0xE8D6; $ui.TxtNowNumber.FontFamily = 'Segoe MDL2 Assets'
        $ui.TxtNowTitle.Text = 'Nothing playing'
        $ui.TxtNowInfo.Text = 'Click Play, Countdown, or the play button beside a song.'
        $ui.SldPos.Value = 0; $ui.SldPos.IsEnabled = $false; $ui.TxtTime.Text = ''
        Update-PlayerButtons
    }
}

function Step-Song([int]$By) {
    <# Previous / Next. In Play or Countdown: the song before or after in that order. After a single song:
       the song above or below it in the list. With nothing playing: starts the list (Next) or the last song (Previous). #>
    if ($script:Queue -and $script:QueueMode -ne 'One') {
        $to = $script:QueuePos + $By
        if ($to -lt 0) { $to = 0 }
        if ($to -ge $script:Queue.Count) { Set-Status 'That was the last song.'; return }
        Start-QueueItem $to; return
    }
    $list = if ($script:Queue) { $script:QueueList } else { $script:Current }
    if (-not $list) { return }
    $songs = @($list.Songs | Where-Object { $_.CanPlay })
    if (-not $songs.Count) { return }
    $at = if ($script:Queue) { $script:Queue[$script:QueuePos] } else { $script:UI.LstSongs.SelectedItem }
    $i = if ($at) { [array]::IndexOf($songs, $at) } else { -1 }
    if ($i -lt 0) { $j = if ($By -gt 0) { 0 } else { $songs.Count - 1 } } else { $j = $i + $By }
    if ($j -lt 0 -or $j -ge $songs.Count) { Set-Status $(if ($By -gt 0) { 'That was the last song in the list.' } else { 'That was the first song in the list.' }); return }
    if ($list -ne $script:Current) { Show-TopList $list }
    $script:UI.LstSongs.SelectedItem = $songs[$j]
    Start-Queue 'One' $songs[$j]
}

function Switch-Pause {
    if (-not $script:Queue) { if ($script:Current) { Start-Queue 'Top' }; return }
    if ($script:Paused) { $script:Player.Play(); $script:Paused = $false } else { $script:Player.Pause(); $script:Paused = $true }
    Update-PlayerButtons
}

function Update-PlayerButtons {
    $ui = $script:UI
    $on = [bool]$script:Queue
    $ui.BtnPlayPause.Content = if ($on -and -not $script:Paused) { [string][char]0xE769 } else { [string][char]0xE768 }
    $ui.BtnStop.IsEnabled = $on
    $list = if ($on) { $script:QueueList } else { $script:Current }
    $songs = if ($list) { @($list.Songs | Where-Object { $_.CanPlay }) } else { @() }
    $prev = $next = $songs.Count -gt 0
    if ($on -and $script:QueueMode -ne 'One') { $prev = $script:QueuePos -gt 0; $next = $script:QueuePos -lt $script:Queue.Count - 1 }
    elseif ($on) { $i = [array]::IndexOf($songs, $script:Queue[$script:QueuePos]); $prev = $i -gt 0; $next = $i -ge 0 -and $i -lt $songs.Count - 1 }
    $ui.BtnPrev.IsEnabled = [bool]$prev
    $ui.BtnNext.IsEnabled = [bool]$next
    $ui.BtnPrev.ToolTip = if ($prev) { 'Previous song' } elseif ($songs.Count) { 'This is the first song' } else { 'No song in this list has a file to play' }
    $ui.BtnNext.ToolTip = if ($next) { 'Next song' } elseif ($songs.Count) { 'This is the last song' } else { 'No song in this list has a file to play' }
    $ui.BtnPlayPause.IsEnabled = $on -or ($script:Current -and @($script:Current.Songs | Where-Object { $_.CanPlay }).Count)
}

function Invoke-PlayerTick {
    $ui = $script:UI
    if (-not $script:Queue) { return }
    $p = $script:Player
    if ($p.NaturalDuration.HasTimeSpan) {
        $len = $p.NaturalDuration.TimeSpan.TotalSeconds
        $pos = $p.Position.TotalSeconds
        if (-not $script:Dragging) { $ui.SldPos.Maximum = [Math]::Max(1, $len); $ui.SldPos.Value = [Math]::Min($pos, $len) }
        $ui.TxtTime.Text = '{0} / {1}' -f (Format-Clock $pos), (Format-Clock $len)
    }
}
#endregion PLAYER

#region SHARE
# ---------------------------------------------------------------------------
#  Make playlist, Save as picture and Print.
# ---------------------------------------------------------------------------
function Export-Playlist([string]$Order, [string]$Target) {
    $l = $script:Current
    if (-not $l) { return }
    $songs = @($l.Songs | Where-Object { $_.CanPlay })
    if ($Order -eq 'Countdown') { [array]::Reverse($songs) }
    if (-not $songs.Count) { Set-Status 'No song in this list has a file, so there is nothing to put in a playlist.' 'Warn'; return }
    $out = $Target
    if (-not $out) {
        $dlg = New-Object Microsoft.Win32.SaveFileDialog
        $dlg.Title = 'Save the playlist'
        $dlg.Filter = 'M3U8 playlist (suits most players)|*.m3u8|M3U playlist (older players)|*.m3u'
        $dlg.FileName = Get-SafeName ($l.Name + $(if ($Order -eq 'Countdown') { ' (countdown)' } else { '' }))
        $dir = [string]$script:Settings.PlaylistDir
        if (-not ($dir -and (Test-Path -LiteralPath $dir -PathType Container))) { $dir = Get-MusicFolder }
        if (-not ($dir -and (Test-Path -LiteralPath $dir -PathType Container))) { $dir = [Environment]::GetFolderPath('MyMusic') }
        $dlg.InitialDirectory = $dir
        if (-not $dlg.ShowDialog($script:Window)) { return }
        $out = $dlg.FileName
    }
    $lines = New-Object Collections.ArrayList
    [void]$lines.Add('#EXTM3U')
    [void]$lines.Add("#PLAYLIST:$($l.Name)")
    foreach ($s in $songs) {
        $secs = -1
        [void]$lines.Add(('#EXTINF:{0},{1}{2}' -f $secs, $(if ($s.Artist) { "$($s.Artist) - " } else { '' }), $s.Title))
        [void]$lines.Add($s.Path)
    }
    $enc = if ($out -like '*.m3u8') { New-Object Text.UTF8Encoding $false } else { [Text.Encoding]::Default }
    [IO.File]::WriteAllLines($out, [string[]]$lines, $enc)
    $script:Settings.PlaylistDir = Split-Path -Parent $out
    Save-AppSetting
    $left = $l.Songs.Count - $songs.Count
    Set-Status ('Saved the playlist {0} ({1}{2}).' -f [IO.Path]::GetFileName($out), (Get-Plural $songs.Count 'song' 'songs'), $(if ($left) { ", $left without a file left out" } else { '' })) 'Good'
}

function New-ListVisual {
    <# The list drawn as a picture: an emerald band with its name, then the songs. Always the light look, to share. #>
    param([MyTop10s.TopList]$List)
    $x = @'
<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Width="1080" Background="#F2F7F4" TextOptions.TextFormattingMode="Ideal">
  <StackPanel>
    <Border Padding="64,52,64,46">
      <Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#14A862" Offset="0"/><GradientStop Color="ACCENT" Offset="0.55"/><GradientStop Color="#08603A" Offset="1"/></LinearGradientBrush></Border.Background>
      <DockPanel>
        <Border DockPanel.Dock="Right" Width="130" Height="130" CornerRadius="65" BorderBrush="#66FFFFFF" BorderThickness="4" VerticalAlignment="Center" Margin="30,0,0,0">
          <StackPanel VerticalAlignment="Center">
            <TextBlock Text="TOP" Foreground="#D8FFEA" FontFamily="Segoe UI" FontSize="22" FontWeight="SemiBold" HorizontalAlignment="Center"/>
            <TextBlock Text="10" Foreground="White" FontFamily="Segoe UI Black" FontSize="54" HorizontalAlignment="Center" Margin="0,-14,0,0"/>
          </StackPanel>
        </Border>
        <StackPanel VerticalAlignment="Center">
          <TextBlock Name="PicCat" Foreground="#D8FFEA" FontFamily="Segoe UI" FontSize="24" FontWeight="SemiBold"/>
          <TextBlock Name="PicTitle" Foreground="White" FontFamily="Segoe UI" FontSize="54" FontWeight="Bold" TextWrapping="Wrap" Margin="0,2,0,0"/>
        </StackPanel>
      </DockPanel>
    </Border>
    <StackPanel Name="PicRows" Margin="44,30,44,10"/>
    <TextBlock Name="PicFoot" Foreground="#6A8577" FontFamily="Segoe UI" FontSize="18" HorizontalAlignment="Center" Margin="0,8,0,34"/>
  </StackPanel>
</Border>
'@
    $v = [Windows.Markup.XamlReader]::Parse($x.Replace('ACCENT', $script:AccentColour))
    $v.FindName('PicCat').Text = $List.Category.ToUpper()
    $v.FindName('PicTitle').Text = $List.Name
    $v.FindName('PicFoot').Text = "Made with My Top 10s  $script:Dot  $((Get-Date).ToString('d MMMM yyyy'))"
    $rows = $v.FindName('PicRows')
    $conv = New-Object Windows.Media.BrushConverter
    foreach ($s in $List.Songs) {
        $card = New-Object Windows.Controls.Border
        $card.Background = $conv.ConvertFromString('#FFFFFF'); $card.CornerRadius = 16; $card.Padding = '18,14,24,14'; $card.Margin = '0,0,0,12'
        $card.BorderBrush = $conv.ConvertFromString('#DCE9E1'); $card.BorderThickness = 1
        $dp = New-Object Windows.Controls.DockPanel
        $badge = New-Object Windows.Controls.Border
        $badge.Width = 68; $badge.Height = 68; $badge.CornerRadius = 34; $badge.Margin = '0,0,22,0'; $badge.VerticalAlignment = 'Center'
        $badge.Background = $conv.ConvertFromString($(if ($s.Number -eq 1) { '#D4A017' } else { $script:FillColour }))
        $num = New-Object Windows.Controls.TextBlock
        $num.Text = [string]$s.Number; $num.FontFamily = 'Segoe UI'; $num.FontSize = 32; $num.FontWeight = 'Bold'; $num.Foreground = [Windows.Media.Brushes]::White
        $num.HorizontalAlignment = 'Center'; $num.VerticalAlignment = 'Center'
        $badge.Child = $num
        [Windows.Controls.DockPanel]::SetDock($badge, 'Left')
        [void]$dp.Children.Add($badge)
        $sp = New-Object Windows.Controls.StackPanel
        $sp.VerticalAlignment = 'Center'
        $t = New-Object Windows.Controls.TextBlock
        $t.Text = $s.Title; $t.FontFamily = 'Segoe UI'; $t.FontSize = 30; $t.FontWeight = 'SemiBold'; $t.Foreground = $conv.ConvertFromString('#11261A'); $t.TextTrimming = 'CharacterEllipsis'
        [void]$sp.Children.Add($t)
        if ($s.Artist) {
            $a = New-Object Windows.Controls.TextBlock
            $a.Text = $s.Artist; $a.FontFamily = 'Segoe UI'; $a.FontSize = 22; $a.Foreground = $conv.ConvertFromString('#4A6656'); $a.TextTrimming = 'CharacterEllipsis'
            [void]$sp.Children.Add($a)
        }
        if ($s.Note) {
            $n = New-Object Windows.Controls.TextBlock
            $n.Text = $s.Note; $n.FontFamily = 'Segoe UI'; $n.FontSize = 18; $n.FontStyle = 'Italic'; $n.Foreground = $conv.ConvertFromString('#6A8577'); $n.TextWrapping = 'Wrap'; $n.Margin = '0,3,0,0'
            [void]$sp.Children.Add($n)
        }
        [void]$dp.Children.Add($sp)
        $card.Child = $dp
        [void]$rows.Children.Add($card)
    }
    $v.Measure((New-Object Windows.Size 1080, ([double]::PositiveInfinity)))
    $v.Arrange((New-Object Windows.Rect 0, 0, 1080, $v.DesiredSize.Height))
    $v.UpdateLayout()
    return $v
}

function Save-ListPicture {
    param([string]$Target)
    $l = $script:Current
    if (-not $l -or -not $l.Songs.Count) { return }
    if (-not $Target) {
        $dlg = New-Object Microsoft.Win32.SaveFileDialog
        $dlg.Title = 'Save the list as a picture'
        $dlg.Filter = 'PNG picture|*.png'
        $dlg.FileName = Get-SafeName $l.Name
        $dlg.InitialDirectory = [Environment]::GetFolderPath('MyPictures')
        if (-not $dlg.ShowDialog($script:Window)) { return }
        $Target = $dlg.FileName
    }
    $v = New-ListVisual $l
    $scale = 2
    $w = [int][Math]::Ceiling($v.ActualWidth * $scale); $h = [int][Math]::Ceiling($v.ActualHeight * $scale)
    $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap $w, $h, (96 * $scale), (96 * $scale), ([Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($v)
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $fs = [IO.File]::Create($Target)
    try { $enc.Save($fs) } finally { $fs.Close() }
    Set-Status "Saved the picture $([IO.Path]::GetFileName($Target))." 'Good'
    return $Target
}

function New-ListDocument {
    <# The list as a page to print: its name, category and a table of the songs. #>
    param([MyTop10s.TopList]$List)
    $conv = New-Object Windows.Media.BrushConverter
    $green = $conv.ConvertFromString($script:FillColour)
    $doc = New-Object Windows.Documents.FlowDocument
    $doc.FontFamily = 'Segoe UI'; $doc.FontSize = 14; $doc.PagePadding = '64'
    $p = New-Object Windows.Documents.Paragraph (New-Object Windows.Documents.Run $List.Category.ToUpper())
    $p.Foreground = $green; $p.FontWeight = 'SemiBold'; $p.FontSize = 13; $p.Margin = '0'
    $doc.Blocks.Add($p)
    $p = New-Object Windows.Documents.Paragraph (New-Object Windows.Documents.Run $List.Name)
    $p.FontSize = 28; $p.FontWeight = 'Bold'; $p.Margin = '0,2,0,16'
    $doc.Blocks.Add($p)
    $table = New-Object Windows.Documents.Table
    $table.CellSpacing = 0
    foreach ($wd in 60, 330, 230) { $c = New-Object Windows.Documents.TableColumn; $c.Width = New-Object Windows.GridLength $wd; $table.Columns.Add($c) }
    $group = New-Object Windows.Documents.TableRowGroup
    $table.RowGroups.Add($group)
    $cell = {
        param([string]$Text, [bool]$Bold, [double]$Size = 14)
        $par = New-Object Windows.Documents.Paragraph (New-Object Windows.Documents.Run $Text)
        $par.Margin = '0'
        if ($Bold) { $par.FontWeight = 'SemiBold' }
        $par.FontSize = $Size
        $tc = New-Object Windows.Documents.TableCell $par
        $tc.Padding = '6,7'; $tc.BorderBrush = $conv.ConvertFromString('#C9D8CF'); $tc.BorderThickness = '0,0,0,1'
        return $tc
    }
    foreach ($s in $List.Songs) {
        $row = New-Object Windows.Documents.TableRow
        $n = & $cell ([string]$s.Number) $true 18
        $n.Blocks.FirstBlock.Foreground = $green
        $row.Cells.Add($n)
        $tc = & $cell $s.Title $true
        if ($s.Note) {
            $np = New-Object Windows.Documents.Paragraph (New-Object Windows.Documents.Run $s.Note)
            $np.FontStyle = 'Italic'; $np.FontSize = 12; $np.Margin = '0,2,0,0'; $np.Foreground = $conv.ConvertFromString('#55695D')
            $tc.Blocks.Add($np)
        }
        $row.Cells.Add($tc)
        $row.Cells.Add((& $cell $s.Artist $false))
        $group.Rows.Add($row)
    }
    $doc.Blocks.Add($table)
    $p = New-Object Windows.Documents.Paragraph (New-Object Windows.Documents.Run "My Top 10s  $script:Dot  $((Get-Date).ToString('d MMMM yyyy'))")
    $p.FontSize = 11; $p.Foreground = $conv.ConvertFromString('#7A8C81'); $p.Margin = '0,18,0,0'
    $doc.Blocks.Add($p)
    return $doc
}

function Invoke-ListPrint {
    $l = $script:Current
    if (-not $l -or -not $l.Songs.Count) { return }
    $pd = New-Object Windows.Controls.PrintDialog
    if (-not $pd.ShowDialog()) { return }
    $doc = New-ListDocument $l
    $doc.PageWidth = $pd.PrintableAreaWidth; $doc.PageHeight = $pd.PrintableAreaHeight
    $doc.ColumnWidth = $pd.PrintableAreaWidth
    $pd.PrintDocument(([Windows.Documents.IDocumentPaginatorSource]$doc).DocumentPaginator, "My Top 10s - $($l.Name)")
    Set-Status "Sent $($l.Name) to the printer." 'Good'
}
#endregion SHARE

# ---------------------------------------------------------------------------
#  Start
# ---------------------------------------------------------------------------
try {
    try { Import-TopLists }
    catch {
        $keep = Join-Path $script:DataDir ('lists.unreadable-{0}.json' -f (Get-Date).ToString('yyyyMMdd-HHmmss'))
        Write-AppLog "lists.json couldn't be read ($($_.Exception.Message)); kept as $keep"
        if (Test-Path -LiteralPath $script:ListsPath) { Move-Item -LiteralPath $script:ListsPath -Destination $keep -Force }
        $script:Lists.Clear()
        $script:StartWarning = "Your lists file couldn't be read, so it was put aside as $([IO.Path]::GetFileName($keep)) in $script:DataDir and My Top 10s started empty."
    }

    $window = New-XamlWindow $mainXaml
    $script:Window = $window
    $window.Title = "$script:AppName v$script:AppVersion"   # name and version, so the title bar always shows which build is running
    $ui = @{}
    foreach ($n in 'BtnImport', 'BtnNewList', 'ImgLogo', 'BtnSettings', 'BtnHelp', 'BtnAbout', 'TxtCounts', 'TxtStatus',
                   'BtnCategories', 'BtnClearSearch', 'TxtSearch', 'TxtSearchHint', 'LstLists', 'TxtNoMatch', 'PanelNoLists', 'BtnFirstList', 'BtnFirstImport',
                   'MnuListPlay', 'MnuListCountdown', 'MnuListEdit', 'MnuListDelete',
                   'PanelList', 'BtnEditList', 'BtnDeleteList', 'TxtListCat', 'TxtListName', 'TxtListInfo',
                   'BtnAddSong', 'BtnPlay', 'BtnCountdown', 'BtnPlaylist', 'MnuPlaylistTop', 'MnuPlaylistCountdown', 'BtnPicture', 'BtnPrint',
                   'BoxNowNumber', 'TxtNowNumber', 'BtnMute', 'SldVolume', 'TxtVolume', 'BtnPrev', 'BtnPlayPause', 'BtnStop', 'BtnNext', 'TxtNowTitle', 'TxtNowInfo', 'TxtTime', 'SldPos',
                   'BtnUp', 'BtnDown', 'BtnEditSong', 'BtnFindSong', 'BtnRemoveSong',
                   'LstSongs', 'MnuSongPlay', 'MnuSongEdit', 'MnuSongFind', 'MnuSongFolder', 'MnuSongUp', 'MnuSongDown', 'MnuSongRemove',
                   'PanelNoSongs', 'PanelNoList', 'ImgBig', 'TxtNoList') {
        $ui[$n] = $window.FindName($n)
        if (-not $ui[$n]) { throw "The window has no $n." }
    }
    $script:UI = $ui
    $ui.ImgLogo.Source = Get-AssetImage 'My-Top-10s.png'
    $ui.ImgBig.Source = $ui.ImgLogo.Source

    # Where the window was last (kept on screen).
    if ($script:Settings.Window -match '^(-?\d+),(-?\d+),(\d+),(\d+),([01])$') {
        $l = [double]$Matches[1]; $t = [double]$Matches[2]; $wd = [double]$Matches[3]; $ht = [double]$Matches[4]
        $vl = [Windows.SystemParameters]::VirtualScreenLeft; $vt = [Windows.SystemParameters]::VirtualScreenTop
        $vw = [Windows.SystemParameters]::VirtualScreenWidth; $vh = [Windows.SystemParameters]::VirtualScreenHeight
        if ($wd -ge $window.MinWidth -and $ht -ge $window.MinHeight -and $l + 100 -lt $vl + $vw -and $t + 50 -lt $vt + $vh -and $l + $wd -gt $vl + 100 -and $t -ge $vt - 10) {
            $window.WindowStartupLocation = 'Manual'
            $window.Left = $l; $window.Top = $t; $window.Width = [Math]::Min($wd, $vw); $window.Height = [Math]::Min($ht, $vh)
            if ($Matches[5] -eq '1') { $window.WindowState = 'Maximized' }
        }
    }

    # The lists on the left, grouped by category and sorted.
    $script:ListView = [Windows.Data.CollectionViewSource]::GetDefaultView($script:Lists)
    $script:ListView.GroupDescriptions.Add((New-Object Windows.Data.PropertyGroupDescription 'Category'))
    $script:ListView.SortDescriptions.Add((New-Object ComponentModel.SortDescription 'Category', 'Ascending'))
    $script:ListView.SortDescriptions.Add((New-Object ComponentModel.SortDescription 'Name', 'Ascending'))
    $script:ListView.Filter = [Predicate[object]] { param($o) Test-ListMatch $o }
    $ui.LstLists.ItemsSource = $script:ListView
    $ui.LstLists.Add_SelectionChanged({
            if ($script:Selecting) { return }
            $it = $ui.LstLists.SelectedItem
            if ($it -and $it -ne $script:Current) { Invoke-Safely { Show-TopList $it } }
        })
    $ui.LstLists.Add_PreviewMouseRightButtonDown({
            param($s, $e)
            $o = Get-ItemFromSource $e.OriginalSource
            if ($o) { $o.IsSelected = $true }
        })
    $ui.LstLists.Add_ContextMenuOpening({ param($s, $e) if (-not $script:Current) { $e.Handled = $true } })
    $ui.MnuListPlay.Add_Click({ Invoke-Safely { Start-Queue 'Top' } })
    $ui.MnuListCountdown.Add_Click({ Invoke-Safely { Start-Queue 'Countdown' } })
    $ui.MnuListEdit.Add_Click({ Invoke-Safely { Edit-TopList } })
    $ui.MnuListDelete.Add_Click({ Invoke-Safely { Remove-TopList } })

    # Search: lists, categories and songs. Clear or Esc empties it.
    $ui.TxtSearch.Add_TextChanged({
            $ui.BtnClearSearch.IsEnabled = [bool]$ui.TxtSearch.Text
            $ui.TxtSearchHint.Visibility = if ($ui.TxtSearch.Text) { 'Collapsed' } else { 'Visible' }
            Update-ListView
        })
    $ui.TxtSearch.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'Escape' -and $s.Text) { $s.Clear(); $e.Handled = $true } })
    $ui.BtnClearSearch.Add_Click({ $ui.TxtSearch.Clear(); [void]$ui.TxtSearch.Focus() })

    # Top and bottom bars.
    $ui.BtnNewList.Add_Click({ Invoke-Safely { New-TopList } })
    $ui.BtnFirstList.Add_Click({ Invoke-Safely { New-TopList } })
    $ui.BtnImport.Add_Click({ Invoke-Safely { [void](Show-ImportForm) } })
    $ui.BtnFirstImport.Add_Click({ Invoke-Safely { [void](Show-ImportForm) } })
    $ui.BtnCategories.Add_Click({ Invoke-Safely { Show-CategoriesForm; if ($script:Current) { Update-ListHeader } } })
    $ui.BtnSettings.Add_Click({ Invoke-Safely { Show-Settings } })
    $ui.BtnHelp.Add_Click({ Show-Help })
    $ui.BtnAbout.Add_Click({ Show-About -Owner $window })

    # The chosen list.
    $ui.BtnEditList.Add_Click({ Invoke-Safely { Edit-TopList } })
    $ui.BtnDeleteList.Add_Click({ Invoke-Safely { Remove-TopList } })
    $ui.BtnAddSong.Add_Click({ Invoke-Safely { Add-SongToList } })
    $ui.BtnPlay.Add_Click({ Invoke-Safely { Start-Queue 'Top' } })
    $ui.BtnCountdown.Add_Click({ Invoke-Safely { Start-Queue 'Countdown' } })
    $ui.BtnPlaylist.Add_Click({
            $m = $ui.BtnPlaylist.ContextMenu
            $m.PlacementTarget = $ui.BtnPlaylist; $m.Placement = 'Bottom'; $m.IsOpen = $true
        })
    $ui.MnuPlaylistTop.Add_Click({ Invoke-Safely { Export-Playlist 'Top' } })
    $ui.MnuPlaylistCountdown.Add_Click({ Invoke-Safely { Export-Playlist 'Countdown' } })
    $ui.BtnPicture.Add_Click({ Invoke-Safely { [void](Save-ListPicture) } })
    $ui.BtnPrint.Add_Click({ Invoke-Safely { Invoke-ListPrint } })

    # The songs: play buttons, double-click, the buttons underneath, the right-click menu and drag to move.
    $ui.LstSongs.AddHandler([Windows.Controls.Button]::ClickEvent, [Windows.RoutedEventHandler] {
            param($s, $e)
            $b = $e.OriginalSource
            if (-not ($b -is [Windows.Controls.Button]) -or $b.Uid -ne 'Play') { return }
            $song = $b.DataContext
            if (-not ($song -is [MyTop10s.Song])) { return }
            $e.Handled = $true
            $ui.LstSongs.SelectedItem = $song
            Invoke-Safely { if ($song.Playing) { Stop-Player } else { Start-Queue 'One' $song } }
        })
    $ui.LstSongs.Add_MouseDoubleClick({
            param($s, $e)
            if (Test-InButton $e.OriginalSource) { return }
            $o = Get-ItemFromSource $e.OriginalSource
            if ($o -and $o.DataContext) { Invoke-Safely { Edit-Song $o.DataContext } }
        })
    $ui.LstSongs.Add_SelectionChanged({ Update-SongButtons })
    $ui.LstSongs.Add_PreviewMouseRightButtonDown({
            param($s, $e)
            $o = Get-ItemFromSource $e.OriginalSource
            if ($o) { $o.IsSelected = $true }
        })
    $ui.LstSongs.Add_ContextMenuOpening({
            param($s, $e)
            $song = $ui.LstSongs.SelectedItem
            if (-not $song) { $e.Handled = $true; return }
            $ui.MnuSongPlay.Header = if ($song.Playing) { 'Stop' } else { 'Play' }
            $ui.MnuSongPlay.IsEnabled = $song.CanPlay
            $ui.MnuSongFolder.IsEnabled = $song.CanPlay
            $ui.MnuSongUp.IsEnabled = $ui.LstSongs.SelectedIndex -gt 0
            $ui.MnuSongDown.IsEnabled = $ui.LstSongs.SelectedIndex -lt $script:Current.Songs.Count - 1
        })
    $ui.MnuSongPlay.Add_Click({ $song = $ui.LstSongs.SelectedItem; Invoke-Safely { if ($song.Playing) { Stop-Player } else { Start-Queue 'One' $song } } })
    $ui.MnuSongEdit.Add_Click({ Invoke-Safely { Edit-Song } })
    $ui.MnuSongFind.Add_Click({ Invoke-Safely { Find-SongFile } })
    $ui.MnuSongFolder.Add_Click({ Invoke-Safely { Show-SongInFolder } })
    $ui.MnuSongUp.Add_Click({ Invoke-Safely { Move-Song $ui.LstSongs.SelectedIndex ($ui.LstSongs.SelectedIndex - 1) } })
    $ui.MnuSongDown.Add_Click({ Invoke-Safely { Move-Song $ui.LstSongs.SelectedIndex ($ui.LstSongs.SelectedIndex + 1) } })
    $ui.MnuSongRemove.Add_Click({ Invoke-Safely { Remove-Song } })
    $ui.BtnUp.Add_Click({ Invoke-Safely { Move-Song $ui.LstSongs.SelectedIndex ($ui.LstSongs.SelectedIndex - 1) } })
    $ui.BtnDown.Add_Click({ Invoke-Safely { Move-Song $ui.LstSongs.SelectedIndex ($ui.LstSongs.SelectedIndex + 1) } })
    $ui.BtnEditSong.Add_Click({ Invoke-Safely { Edit-Song } })
    $ui.BtnFindSong.Add_Click({ Invoke-Safely { Find-SongFile } })
    $ui.BtnRemoveSong.Add_Click({ Invoke-Safely { Remove-Song } })

    $ui.LstSongs.Add_PreviewMouseLeftButtonDown({
            param($s, $e)
            $script:DragSong = $null
            if (Test-InButton $e.OriginalSource) { return }
            $o = Get-ItemFromSource $e.OriginalSource
            if ($o) { $script:DragSong = $o.DataContext; $script:DragStart = $e.GetPosition($ui.LstSongs) }
        })
    $ui.LstSongs.Add_PreviewMouseMove({
            param($s, $e)
            if ($e.LeftButton -ne 'Pressed' -or -not $script:DragSong) { return }
            $p = $e.GetPosition($ui.LstSongs)
            if ([Math]::Abs($p.X - $script:DragStart.X) -lt [Windows.SystemParameters]::MinimumHorizontalDragDistance -and
                [Math]::Abs($p.Y - $script:DragStart.Y) -lt [Windows.SystemParameters]::MinimumVerticalDragDistance) { return }
            $song = $script:DragSong; $script:DragSong = $null
            $data = New-Object Windows.DataObject
            $data.SetData('MyTop10sSong', $song.Number)
            [void][Windows.DragDrop]::DoDragDrop($ui.LstSongs, $data, [Windows.DragDropEffects]::Move)
        })
    $ui.LstSongs.Add_DragOver({
            param($s, $e)
            $e.Effects = if ($e.Data.GetDataPresent('MyTop10sSong')) { [Windows.DragDropEffects]::Move } else { [Windows.DragDropEffects]::None }
            $e.Handled = $true
        })
    $ui.LstSongs.Add_Drop({
            param($s, $e)
            if (-not $e.Data.GetDataPresent('MyTop10sSong') -or -not $script:Current) { return }
            $from = [int]$e.Data.GetData('MyTop10sSong') - 1
            $o = Get-ItemFromSource $e.OriginalSource
            $to = if ($o -and $o.DataContext) { $script:Current.Songs.IndexOf($o.DataContext) } else { $script:Current.Songs.Count - 1 }
            Invoke-Safely { Move-Song $from $to }
        })

    # The player.
    $script:Player.Add_MediaEnded({ Invoke-Safely { Start-QueueItem ($script:QueuePos + 1) } })
    $script:Player.Add_MediaFailed({
            param($s, $e)
            $song = if ($script:Queue) { $script:Queue[$script:QueuePos] } else { $null }
            Write-AppLog "Couldn't play $($song.Path): $($e.ErrorException.Message)"
            Set-Status "Windows couldn't play $([IO.Path]::GetFileName($song.Path)): $($e.ErrorException.Message)" 'Warn'
            Invoke-Safely { Start-QueueItem ($script:QueuePos + 1) }
        })
    $ui.BtnPlayPause.Add_Click({ Invoke-Safely { Switch-Pause } })
    $ui.BtnStop.Add_Click({ Stop-Player })
    $ui.BtnPrev.Add_Click({ Invoke-Safely { Step-Song -1 } })
    $ui.BtnNext.Add_Click({ Invoke-Safely { Step-Song 1 } })
    $ui.SldPos.Add_PreviewMouseLeftButtonDown({ $script:Dragging = $true })
    # Volume: remembered between starts; the speaker button turns the sound off and back on.
    $ui.SldVolume.Value = $script:Settings.Volume
    $setVolume = {
        $v = [int][Math]::Round($ui.SldVolume.Value)
        $script:Player.Volume = $v / 100
        $ui.TxtVolume.Text = "$v%"
        $ui.BtnMute.Content = if ($v -eq 0) { [string][char]0xE74F } elseif ($v -lt 34) { [string][char]0xE993 } elseif ($v -lt 67) { [string][char]0xE994 } else { [string][char]0xE995 }
        $script:Settings.Volume = $v
    }
    & $setVolume
    $ui.SldVolume.Add_ValueChanged($setVolume)
    $ui.BtnMute.Add_Click({
            if ($ui.SldVolume.Value -gt 0) { $script:VolumeBefore = $ui.SldVolume.Value; $ui.SldVolume.Value = 0 }
            else { $ui.SldVolume.Value = if ($script:VolumeBefore -gt 0) { $script:VolumeBefore } else { 80 } }
        })
    $ui.SldPos.Add_PreviewMouseLeftButtonUp({
            $script:Dragging = $false
            if ($script:Queue) { $script:Player.Position = [TimeSpan]::FromSeconds($ui.SldPos.Value) }
        })
    Stop-Player

    # Keys: F1 Help; Space play/pause; Ctrl+Up/Down move; Delete remove (not while typing in a box).
    $window.Add_PreviewKeyDown({
            param($s, $e)
            if ($e.Key -eq 'F1') { $e.Handled = $true; Show-Help; return }
            $focus = [Windows.Input.Keyboard]::FocusedElement
            if ($focus -is [Windows.Controls.TextBox]) { return }
            $ctrl = [Windows.Input.Keyboard]::Modifiers -eq [Windows.Input.ModifierKeys]::Control
            $i = $ui.LstSongs.SelectedIndex
            if ($e.Key -eq 'Space' -and [Windows.Input.Keyboard]::Modifiers -eq 'None') { $e.Handled = $true; Invoke-Safely { Switch-Pause } }
            elseif ($ctrl -and $e.Key -eq 'Up' -and $i -gt 0) { $e.Handled = $true; Invoke-Safely { Move-Song $i ($i - 1) } }
            elseif ($ctrl -and $e.Key -eq 'Down' -and $i -ge 0) { $e.Handled = $true; Invoke-Safely { Move-Song $i ($i + 1) } }
            elseif ($e.Key -eq 'Delete' -and $i -ge 0 -and $ui.LstSongs.IsKeyboardFocusWithin) { $e.Handled = $true; Invoke-Safely { Remove-Song } }
        })
    # Back from File Explorer: check the files again.
    $window.Add_Activated({
            if ($script:Current -and -not $script:Starting) {
                $before = $script:Current.Missing
                foreach ($s in $script:Current.Songs) { $s.Check() }
                if ($script:Current.Missing -ne $before) { Update-ListHeader }
            }
        })

    $script:Timer = New-Object Windows.Threading.DispatcherTimer
    $script:Timer.Interval = [TimeSpan]::FromMilliseconds(250)
    $script:Timer.Add_Tick({ try { Invoke-PlayerTick } catch { Write-AppLog "Tick: $($_.Exception.Message)" } })
    $script:IndexTimer = New-Object Windows.Threading.DispatcherTimer
    $script:IndexTimer.Interval = [TimeSpan]::FromMilliseconds(400)
    $script:IndexTimer.Add_Tick({
            $job = $script:IndexJob
            if (-not $job) { $this.Stop(); return }
            if ($job.Done) { $this.Stop(); Invoke-Safely { Complete-MusicIndex }; return }
            Set-Status ('Reading your music: {0:N0} songs so far...' -f $job.Found)
            if ($script:SettingsInfo) { $script:SettingsInfo.Text = Get-IndexInfo }
        })

    $script:Starting = $true
    $window.Add_ContentRendered({
            Invoke-Safely {
                $last = $script:Lists | Where-Object { $_.Id -eq $script:Settings.LastList } | Select-Object -First 1
                if (-not $last) { $last = @($script:ListView)[0] }
                Show-TopList $last
                Update-ListView
                $script:Timer.Start()
                if ($script:StartWarning) { Set-Status $script:StartWarning 'Bad' }
                elseif (-not $script:Lists.Count) { Set-Status 'Welcome! Click New list to make your first top 10, or Import lists to bring in lists you already have.' }
                else { Set-Status 'Pick a list on the left.' }
                # The music index: the copy from last time at once, then read the folder again if it's over a day old.
                $m = Get-MusicFolder
                if ($m) {
                    try { $script:Tracks = [MyTop10s.Library]::Load($script:IndexPath, $m) } catch { Write-AppLog "Index cache: $($_.Exception.Message)" }
                    $old = -not (Test-Path -LiteralPath $script:IndexPath) -or ((Get-Date) - (Get-Item -LiteralPath $script:IndexPath).LastWriteTime).TotalHours -gt 24
                    if (-not $script:Tracks -or -not $script:Tracks.Count -or $old) { [void](Start-MusicIndex) }
                    elseif ($script:Settings.AutoLink) {
                        $n = Repair-MissingSong
                        if ($n) { Set-Status ('{0} linked to your music by themselves.' -f (Get-Plural $n 'missing song was' 'missing songs were')) 'Good' }
                    }
                }
                $script:Starting = $false
                if ($env:MT_TEST_HOOK) { . $env:MT_TEST_HOOK }
            }
        })
    $window.Add_Closing({
            try { Stop-Player } catch { Write-Verbose 'player' }
            if ($script:IndexJob) { $script:IndexJob.Cancel = $true }
            $b = $window.RestoreBounds
            if ($b.Width -gt 0 -and $b.Height -gt 0 -and -not [double]::IsInfinity($b.Width)) {
                $script:Settings.Window = '{0},{1},{2},{3},{4}' -f [int]$b.Left, [int]$b.Top, [int]$b.Width, [int]$b.Height, $(if ($window.WindowState -eq 'Maximized') { 1 } else { 0 })
            }
            Save-AppSetting
            $script:Timer.Stop(); $script:IndexTimer.Stop()
        })
    if ($env:MT_SELFTEST -and (Test-Path -LiteralPath $env:MT_SELFTEST)) { . $env:MT_SELFTEST }   # tests only (tools\Test-Start.ps1, not in the release)
    Write-AppLog "Started v$script:AppVersion from $script:ProgramDir ($($script:Lists.Count) lists)"
    [void]$window.ShowDialog()
} catch {
    $inner = $_.Exception.InnerException
    $where = if ($inner -and $inner.ErrorRecord) { $inner.ErrorRecord.InvocationInfo.PositionMessage + ' ' + $inner.ErrorRecord.ScriptStackTrace } else { $_.InvocationInfo.PositionMessage }
    Write-AppLog "Error: $($_.Exception.Message) $where"
    [void](Show-AppMessage "$script:AppName couldn't start:`n`n$($_.Exception.Message)`n`nDetails are in $script:LogPath" -Owner $null)
    exit 1
}
